import CryptoKit
import Foundation
import GRDB

/// The database actor (docs/02-architecture.md). Owns `pano.sqlite` and the sibling
/// `Blobs/` directory, applies migrations, and serialises every read and write.
public actor Store {
    private let dbQueue: DatabaseQueue
    private let blobsURL: URL
    private var retention: RetentionRules

    /// Opens (or creates) the database and blob directory inside `folder`.
    public init(folder: URL, retention: RetentionRules = RetentionRules()) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.blobsURL = folder.appendingPathComponent("Blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobsURL, withIntermediateDirectories: true)

        var config = Configuration()
        config.foreignKeysEnabled = true
        self.dbQueue = try DatabaseQueue(path: folder.appendingPathComponent("pano.sqlite").path, configuration: config)
        try dbQueue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = WAL")
        }
        self.retention = retention
        try Migrations.migrator().migrate(dbQueue)
    }

    // MARK: Insert with dedup

    /// Inserts a capture, or, when an identical payload already exists, bumps its
    /// `copy_count` and `last_seen_at` and returns the existing row's id.
    @discardableResult
    public func insert(_ capture: ClipCapture, now: Date = Date()) throws -> Int64 {
        try dbQueue.write { db in try self.insertOne(capture, now: now, db: db) }
    }

    /// Insert many captures in a single transaction (bulk import, seeding). Returns the row ids.
    @discardableResult
    public func insertAll(_ captures: [ClipCapture], now: Date = Date()) throws -> [Int64] {
        try dbQueue.write { db in try captures.map { try self.insertOne($0, now: now, db: db) } }
    }

    private func insertOne(_ capture: ClipCapture, now: Date, db: Database) throws -> Int64 {
        let hash = Self.canonicalHash(capture)
        if let existing = try Clip.filter(Clip.Columns.contentHash == hash).fetchOne(db), let id = existing.id {
            try db.execute(
                sql: "UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ? WHERE id = ?",
                arguments: [now, id]
            )
            return id
        }

        var clip = Clip(
            id: nil,
            kind: capture.kind,
            content: capture.content,
            byteSize: capture.representations.reduce(0) { $0 + $1.data.count },
            contentHash: hash,
            sourceBundleId: capture.sourceBundleId,
            sourceName: capture.sourceName,
            language: capture.language,
            ocrText: nil,
            isPinned: false,
            isMasked: capture.isMasked,
            sensitivity: capture.sensitivity,
            copyCount: 1,
            createdAt: now,
            lastSeenAt: now,
            expiresAt: retention.expiry(for: capture, from: now)
        )
        try clip.insert(db)
        let clipId = clip.id ?? db.lastInsertedRowID

        for (position, rep) in capture.representations.enumerated() {
            let (data, blobPath) = try persist(rep, clipId: clipId, position: position)
            try ClipContent(
                clipId: clipId, position: position, uti: rep.uti,
                data: data, blobPath: blobPath, byteSize: rep.data.count
            ).insert(db)
        }
        return clipId
    }

    /// Small representations stay inline; large ones are written to `Blobs/` and referenced by path.
    private func persist(_ rep: ClipCapture.Representation, clipId: Int64, position: Int) throws -> (Data?, String?) {
        guard rep.data.count >= ClipContent.inlineThreshold else {
            return (rep.data, nil)
        }
        let name = "\(clipId)-\(position).bin"
        try rep.data.write(to: blobsURL.appendingPathComponent(name), options: .atomic)
        return (nil, name)
    }

    // MARK: Reads

    public func recent(limit: Int = 200) throws -> [ClipListItem] {
        try dbQueue.read { db in
            try ClipListItem.fetchAll(
                db,
                sql:
                    "SELECT \(ClipListItem.columns) FROM clip ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC LIMIT ?",
                arguments: [limit]
            )
        }
    }

    /// The apps clips came from, most recently copied-from first, for the rail (docs/05-design.md).
    public func sourceApps(limit: Int = 12) throws -> [SourceApp] {
        try dbQueue.read { db in
            try SourceApp.fetchAll(
                db,
                sql: """
                    SELECT source_bundle_id, MAX(source_name) AS source_name, COUNT(*) AS clip_count
                    FROM clip WHERE source_bundle_id IS NOT NULL
                    GROUP BY source_bundle_id ORDER BY MAX(last_seen_at) DESC LIMIT ?
                    """,
                arguments: [limit]
            )
        }
    }

    private static let fuzzyCandidateLimit = 2_000

    /// Structured search: bare words hit the FTS index (Tier 1) and fall back to a bounded fuzzy
    /// scan (Tier 2) when prefix matches are insufficient or FTS cannot tokenize the query;
    /// `app:`/`type:`/`pinned:`/`>7d`/`<2h` become SQL predicates (docs/02-architecture.md).
    /// A terms-only prefix query that fills `limit` stays on the fast top-N-rowids path (<2ms at 100k).
    public func search(_ raw: String, pinboardId: Int64? = nil, limit: Int = 200, now: Date = Date()) throws
        -> [ClipListItem]
    {
        guard limit > 0 else { return [] }
        var query = SearchQuery(parsing: raw)
        query.pinboardId = pinboardId
        let trimmedTerms = query.terms.trimmingCharacters(in: .whitespaces)

        if !query.hasFilters {
            if trimmedTerms.isEmpty { return try recent(limit: limit) }
            let tier1 = try ftsOnly(trimmedTerms, limit: limit)
            if tier1.count >= limit { return tier1 }
            return try appendFuzzyFallback(
                to: tier1,
                terms: trimmedTerms,
                wheres: [],
                args: [],
                limit: limit
            )
        }
        return try filtered(query, terms: trimmedTerms, limit: limit, now: now)
    }

    private func ftsOnly(_ terms: String, limit: Int) throws -> [ClipListItem] {
        guard let pattern = FTS5Pattern(matchingAllPrefixesIn: terms) else { return [] }
        return try dbQueue.read { db in
            try ClipListItem.fetchAll(
                db,
                sql: """
                    SELECT \(ClipListItem.columns) FROM clip
                    WHERE clip.id IN (
                        SELECT rowid FROM clip_fts WHERE clip_fts MATCH ? ORDER BY rowid DESC LIMIT ?
                    )
                    ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
                    """,
                arguments: [pattern, limit]
            )
        }
    }

    private func filtered(_ query: SearchQuery, terms: String, limit: Int, now: Date) throws -> [ClipListItem] {
        let (filterWheres, filterArgs) = filterPredicates(for: query, now: now)

        if terms.isEmpty {
            return try fetchFiltered(wheres: filterWheres, args: filterArgs, limit: limit)
        }

        if let pattern = FTS5Pattern(matchingAllPrefixesIn: terms) {
            var tier1Wheres = ["clip.id IN (SELECT rowid FROM clip_fts WHERE clip_fts MATCH ?)"]
            tier1Wheres.append(contentsOf: filterWheres)
            var tier1Args: [DatabaseValueConvertible] = [pattern]
            tier1Args.append(contentsOf: filterArgs)

            let tier1 = try fetchFiltered(wheres: tier1Wheres, args: tier1Args, limit: limit)
            if tier1.count >= limit { return tier1 }
            return try appendFuzzyFallback(
                to: tier1,
                terms: terms,
                wheres: filterWheres,
                args: filterArgs,
                limit: limit
            )
        }

        // Punctuation-only or non-FTS-tokenizable terms: do not drop the term predicate;
        // route directly to the bounded SQL-filtered candidate fetch + FuzzyMatcher.
        return try appendFuzzyFallback(
            to: [],
            terms: terms,
            wheres: filterWheres,
            args: filterArgs,
            limit: limit
        )
    }

    private func filterPredicates(for query: SearchQuery, now: Date) -> ([String], [DatabaseValueConvertible]) {
        var wheres: [String] = []
        var args: [DatabaseValueConvertible] = []

        if let app = query.app {
            wheres.append("(clip.source_bundle_id LIKE ? OR clip.source_name LIKE ?)")
            args.append("%\(app)%")
            args.append("%\(app)%")
        }
        if let kind = query.kind {
            wheres.append("clip.kind = ?")
            args.append(kind.rawValue)
        }
        if query.pinnedOnly {
            wheres.append("clip.is_pinned = 1")
        }
        if let pinboardId = query.pinboardId {
            wheres.append("clip.id IN (SELECT clip_id FROM pinboard_clip WHERE pinboard_id = ?)")
            args.append(pinboardId)
        }
        if let olderThan = query.olderThan {
            wheres.append("clip.created_at < ?")
            args.append(now.addingTimeInterval(-olderThan))
        }
        if let newerThan = query.newerThan {
            wheres.append("clip.created_at > ?")
            args.append(now.addingTimeInterval(-newerThan))
        }

        return (wheres, args)
    }

    private func fetchFiltered(
        wheres: [String],
        args: [DatabaseValueConvertible],
        limit: Int
    ) throws -> [ClipListItem] {
        let clause = wheres.isEmpty ? "1" : wheres.joined(separator: " AND ")
        var boundArgs = args
        boundArgs.append(limit)
        return try dbQueue.read { db in
            try ClipListItem.fetchAll(
                db,
                sql: """
                    SELECT \(ClipListItem.columns) FROM clip
                    WHERE \(clause)
                    ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
                    LIMIT ?
                    """,
                arguments: StatementArguments(boundArgs)
            )
        }
    }

    private func appendFuzzyFallback(
        to tier1: [ClipListItem],
        terms: String,
        wheres: [String],
        args: [DatabaseValueConvertible],
        limit: Int
    ) throws -> [ClipListItem] {
        let remaining = limit - tier1.count
        guard remaining > 0 else { return tier1 }

        let prepared = FuzzyMatcher.PreparedQuery(raw: terms)
        guard !prepared.isEmpty else { return tier1 }

        let candidates = try fetchFiltered(wheres: wheres, args: args, limit: Self.fuzzyCandidateLimit)
        let seenIds = Set(tier1.map(\.id))

        var scored: [(item: ClipListItem, score: Int)] = []
        scored.reserveCapacity(min(remaining, candidates.count))

        for item in candidates where !seenIds.contains(item.id) {
            if let score = prepared.score(content: item.content, ocrText: item.ocrText) {
                scored.append((item, score))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.item.isPinned != rhs.item.isPinned { return lhs.item.isPinned && !rhs.item.isPinned }
            return lhs.item.lastSeenAt > rhs.item.lastSeenAt
        }

        var combined = tier1
        combined.append(contentsOf: scored.prefix(remaining).map(\.item))
        return combined
    }

    public func contents(of clipId: Int64) throws -> [ClipContent] {
        try dbQueue.read { db in
            try ClipContent.filter(Column("clip_id") == clipId).order(Column("position")).fetchAll(db)
        }
    }

    /// The stored representations of a clip, in order, with their bytes loaded (inline or from a
    /// blob file). This is what PasteService writes back to the pasteboard.
    public func payload(of clipId: Int64) throws -> [(uti: String, data: Data)] {
        try contents(of: clipId).map { content in
            if let data = content.data {
                return (content.uti, data)
            }
            guard let name = content.blobPath else { return (content.uti, Data()) }
            let data = try Data(contentsOf: blobsURL.appendingPathComponent(name))
            return (content.uti, data)
        }
    }

    public func count() throws -> Int {
        try dbQueue.read { db in try Clip.fetchCount(db) }
    }

    /// Bytes on disk: the database file (plus WAL) and every blob. For the status bar.
    public func storageBytes() -> Int64 {
        let fm = FileManager.default
        let folder = blobsURL.deletingLastPathComponent()
        var total: Int64 = 0
        for name in ["pano.sqlite", "pano.sqlite-wal"] {
            total += (try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int64) ?? 0
        }
        for name in (try? fm.contentsOfDirectory(atPath: blobsURL.path)) ?? [] {
            total +=
                (try? fm.attributesOfItem(atPath: blobsURL.appendingPathComponent(name).path)[.size] as? Int64) ?? 0
        }
        return total
    }

    /// Updates the retention windows applied to future inserts. Existing `expires_at` values are
    /// left as they are; a rule change takes effect from the next copy, which is enough for v1.
    public func setRetention(_ rules: RetentionRules) {
        retention = rules
    }

    // MARK: Mutations

    public func setPinned(_ isPinned: Bool, id: Int64) throws {
        _ = try dbQueue.write { db in
            try db.execute(sql: "UPDATE clip SET is_pinned = ? WHERE id = ?", arguments: [isPinned, id])
        }
    }

    /// Deletes one clip and unlinks its blob files. `ON DELETE CASCADE` removes the content rows.
    public func delete(id: Int64) throws {
        let blobs = try dbQueue.write { db -> [String] in
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id = ? AND blob_path IS NOT NULL",
                arguments: [id]
            )
            try db.execute(sql: "DELETE FROM clip WHERE id = ?", arguments: [id])
            return paths
        }
        for name in blobs {
            try? FileManager.default.removeItem(at: blobsURL.appendingPathComponent(name))
        }
    }

    /// Writes OCR text for an image clip: sets `ocr_text` and fills `content` if it was empty, so the
    /// row shows the text and both FTS columns index it (the AFTER UPDATE trigger re-indexes).
    public func setOCRText(_ text: String, id: Int64) throws {
        _ = try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE clip SET ocr_text = ?, content = COALESCE(content, ?) WHERE id = ?",
                arguments: [text, text, id]
            )
        }
    }

    /// Clears the history: deletes every unpinned clip and its blob files, leaving pinned items
    /// and anything on a pinboard.
    /// Returns the number of clips removed.
    @discardableResult
    public func clearHistory() throws -> Int {
        let (deleted, blobs) = try dbQueue.write { db -> (Int, [String]) in
            let ids = try Int64.fetchAll(
                db, sql: "SELECT id FROM clip WHERE is_pinned = 0 AND id NOT IN (SELECT clip_id FROM pinboard_clip)")
            guard !ids.isEmpty else { return (0, []) }
            let list = ids.map { "\($0)" }.joined(separator: ",")
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id IN (\(list)) AND blob_path IS NOT NULL"
            )
            try db.execute(sql: "DELETE FROM clip WHERE id IN (\(list))")
            return (ids.count, paths)
        }
        for name in blobs {
            try? FileManager.default.removeItem(at: blobsURL.appendingPathComponent(name))
        }
        return deleted
    }

    @discardableResult
    public func clearHistory(since cutoff: Date) throws -> Int {
        let (deleted, blobs) = try dbQueue.write { db -> (Int, [String]) in
            let ids = try Int64.fetchAll(
                db,
                sql: """
                    SELECT id FROM clip WHERE last_seen_at >= ? AND is_pinned = 0
                    AND id NOT IN (SELECT clip_id FROM pinboard_clip)
                    """,
                arguments: [cutoff]
            )
            guard !ids.isEmpty else { return (0, []) }
            let list = ids.map { "\($0)" }.joined(separator: ",")
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id IN (\(list)) AND blob_path IS NOT NULL"
            )
            try db.execute(sql: "DELETE FROM clip WHERE id IN (\(list))")
            return (ids.count, paths)
        }
        for name in blobs {
            try? FileManager.default.removeItem(at: blobsURL.appendingPathComponent(name))
        }
        return deleted
    }

    // MARK: Pinboards

    public func pinboards() throws -> [Pinboard] {
        try dbQueue.read { db in try Pinboard.order(Column("sort_order"), Column("id")).fetchAll(db) }
    }

    @discardableResult
    public func createPinboard(name: String, colour: String, icon: String?) throws -> Int64 {
        try dbQueue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO pinboard (name, colour, icon, sort_order)
                    VALUES (?, ?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM pinboard))
                    """,
                arguments: [name, colour, icon]
            )
            return db.lastInsertedRowID
        }
    }

    /// Deletes the board only; its clips stay in the history (`ON DELETE CASCADE` drops the links).
    public func deletePinboard(id: Int64) throws {
        _ = try dbQueue.write { db in try db.execute(sql: "DELETE FROM pinboard WHERE id = ?", arguments: [id]) }
    }

    public func addToPinboard(clipId: Int64, pinboardId: Int64) throws {
        _ = try dbQueue.write { db in
            try db.execute(
                sql: """
                    INSERT OR IGNORE INTO pinboard_clip (pinboard_id, clip_id, sort_order)
                    VALUES (?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM pinboard_clip WHERE pinboard_id = ?))
                    """,
                arguments: [pinboardId, clipId, pinboardId]
            )
        }
    }

    public func removeFromPinboard(clipId: Int64, pinboardId: Int64) throws {
        _ = try dbQueue.write { db in
            try db.execute(
                sql: "DELETE FROM pinboard_clip WHERE pinboard_id = ? AND clip_id = ?", arguments: [pinboardId, clipId])
        }
    }

    public func pinboardIds(of clipId: Int64) throws -> Set<Int64> {
        try dbQueue.read { db in
            Set(
                try Int64.fetchAll(
                    db, sql: "SELECT pinboard_id FROM pinboard_clip WHERE clip_id = ?", arguments: [clipId]))
        }
    }

    // MARK: Exclusion list

    public func excludedApps() throws -> [ExcludedApp] {
        try dbQueue.read { db in
            try ExcludedApp.order(Column("display_name")).fetchAll(db)
        }
    }

    public func excludedBundleIds() throws -> Set<String> {
        try dbQueue.read { db in
            Set(try String.fetchAll(db, sql: "SELECT bundle_id FROM excluded_app"))
        }
    }

    public func addExcludedApp(bundleId: String, displayName: String) throws {
        _ = try dbQueue.write { db in
            try db.execute(
                sql:
                    "INSERT OR REPLACE INTO excluded_app (bundle_id, display_name, excluded_kinds) VALUES (?, ?, NULL)",
                arguments: [bundleId, displayName]
            )
        }
    }

    public func removeExcludedApp(bundleId: String) throws {
        _ = try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM excluded_app WHERE bundle_id = ?", arguments: [bundleId])
        }
    }

    // MARK: Retention

    /// Deletes expired, unpinned clips and their orphaned blob files. Returns rows deleted.
    /// `ON DELETE CASCADE` removes the `clip_content` rows; the blob files it points to are on
    /// disk, so their names are collected before the delete and unlinked afterwards.
    @discardableResult
    public func sweepExpired(now: Date = Date()) throws -> Int {
        let (deleted, orphanedBlobs) = try dbQueue.write { db -> (Int, [String]) in
            let ids = try Int64.fetchAll(
                db,
                sql: """
                    SELECT id FROM clip WHERE expires_at IS NOT NULL AND expires_at < ? AND is_pinned = 0
                    AND id NOT IN (SELECT clip_id FROM pinboard_clip)
                    """,
                arguments: [now]
            )
            guard !ids.isEmpty else { return (0, []) }
            let list = ids.map { "\($0)" }.joined(separator: ",")
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id IN (\(list)) AND blob_path IS NOT NULL"
            )
            try db.execute(sql: "DELETE FROM clip WHERE id IN (\(list))")
            return (ids.count, paths)
        }
        for name in orphanedBlobs {
            try? FileManager.default.removeItem(at: blobsURL.appendingPathComponent(name))
        }
        return deleted
    }

    // MARK: Hashing

    /// SHA-256 identity for dedup. For text-like clips it hashes the text form. For files and images
    /// it hashes the first representation (the file URL or the image bytes) instead of the filename —
    /// otherwise two different files with the same name collide, and re-copying a file whose first
    /// capture lacked the image would keep returning the text-only row.
    static func canonicalHash(_ capture: ClipCapture) -> String {
        let bytes: Data
        switch capture.kind {
        case .image, .file:
            bytes = capture.representations.first?.data ?? Data(capture.content?.utf8 ?? "".utf8)
        default:
            if let content = capture.content, let utf8 = content.data(using: .utf8) {
                bytes = utf8
            } else {
                bytes = capture.representations.first?.data ?? Data()
            }
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
