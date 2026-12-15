import CryptoKit
import Foundation
import GRDB

/// The database actor (docs/02-architecture.md). Owns `pano.sqlite` (via a WAL `DatabasePool`)
/// and the sibling `Blobs/` directory, applies migrations, serves concurrent reads without
/// actor serialization, and performs blob file I/O off the actor and outside SQLite transactions.
public actor Store {
    private let dbPool: DatabasePool
    private let blobsURL: URL
    private var retention: RetentionRules

    private struct PreparedRepresentation: Sendable {
        let position: Int
        let uti: String
        let data: Data?
        let blobPath: String?
        let byteSize: Int
    }

    private struct StagedCapture: Sendable {
        let capture: ClipCapture
        let hash: String
        let byteSize: Int
        let expiresAt: Date
        let prepared: [PreparedRepresentation]?
        let stagedBlobs: [String]
    }

    private enum InsertRaceError: Error {
        case vanishedDuplicate
    }

    /// Opens (or creates) the database and blob directory inside `folder`.
    public init(folder: URL, retention: RetentionRules = RetentionRules()) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.blobsURL = folder.appendingPathComponent("Blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobsURL, withIntermediateDirectories: true)

        var config = Configuration()
        config.foreignKeysEnabled = true
        self.dbPool = try DatabasePool(
            path: folder.appendingPathComponent("pano.sqlite").path,
            configuration: config
        )
        self.retention = retention
        try Migrations.migrator().migrate(dbPool)
    }

    // MARK: Insert with dedup

    /// Inserts a capture, or, when an identical payload already exists, bumps its
    /// `copy_count` and `last_seen_at` and returns the existing row's id.
    @discardableResult
    nonisolated public func insert(_ capture: ClipCapture, now: Date = Date()) async throws -> Int64 {
        let hash = Self.canonicalHash(capture)
        let existingId: Int64? = try await dbPool.read { db in
            try Int64.fetchOne(db, sql: "SELECT id FROM clip WHERE content_hash = ?", arguments: [hash])
        }
        if existingId != nil {
            let updatedId: Int64? = try await dbPool.write { db in
                guard
                    let id = try Int64.fetchOne(
                        db, sql: "SELECT id FROM clip WHERE content_hash = ?", arguments: [hash]
                    )
                else {
                    return nil
                }
                try db.execute(
                    sql: "UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ? WHERE id = ?",
                    arguments: [now, id]
                )
                return id
            }
            if let updatedId {
                return updatedId
            }
        }

        let rules = await currentRetention()
        let (prepared, stagedBlobs) = try await Self.stageRepresentations(
            capture.representations,
            blobsURL: blobsURL
        )
        let byteSize = capture.representations.reduce(0) { $0 + $1.data.count }
        let expiresAt = rules.expiry(for: capture, from: now)

        let result: (id: Int64, inserted: Bool)
        do {
            result = try await dbPool.write { db in
                if let existing = try Clip.filter(Clip.Columns.contentHash == hash).fetchOne(db),
                    let id = existing.id
                {
                    try db.execute(
                        sql: "UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ? WHERE id = ?",
                        arguments: [now, id]
                    )
                    return (id, false)
                }

                var clip = Clip(
                    id: nil,
                    kind: capture.kind,
                    content: capture.content,
                    byteSize: byteSize,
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
                    expiresAt: expiresAt
                )
                try clip.insert(db)
                let clipId = clip.id ?? db.lastInsertedRowID

                for rep in prepared {
                    try ClipContent(
                        clipId: clipId,
                        position: rep.position,
                        uti: rep.uti,
                        data: rep.data,
                        blobPath: rep.blobPath,
                        byteSize: rep.byteSize
                    ).insert(db)
                }
                return (clipId, true)
            }
        } catch {
            await Self.unlinkBlobs(stagedBlobs, in: blobsURL)
            throw error
        }

        if !result.inserted {
            await Self.unlinkBlobs(stagedBlobs, in: blobsURL)
        }
        return result.id
    }

    /// Insert many captures in a single transaction (bulk import, seeding). Returns the row ids.
    @discardableResult
    nonisolated public func insertAll(_ captures: [ClipCapture], now: Date = Date()) async throws -> [Int64] {
        guard !captures.isEmpty else { return [] }

        let hashes = captures.map { Self.canonicalHash($0) }
        var largeHashes = Set<String>()
        for (index, capture) in captures.enumerated()
        where capture.representations.contains(where: { $0.data.count >= ClipContent.inlineThreshold }) {
            largeHashes.insert(hashes[index])
        }

        let rules = await currentRetention()

        for attempt in 0..<2 {
            let existingHashes: Set<String>
            if attempt == 0, !largeHashes.isEmpty {
                let hashesToCheck = largeHashes
                existingHashes = try await dbPool.read { db in
                    var found = Set<String>()
                    for hash in hashesToCheck {
                        if try Int64.fetchOne(
                            db, sql: "SELECT id FROM clip WHERE content_hash = ?", arguments: [hash]
                        ) != nil {
                            found.insert(hash)
                        }
                    }
                    return found
                }
            } else {
                existingHashes = []
            }

            let staged: [StagedCapture]
            let allStagedBlobs: [String]
            if largeHashes.isEmpty {
                staged = zip(captures, hashes).map { capture, hash in
                    let prepared = capture.representations.enumerated().map { position, rep in
                        PreparedRepresentation(
                            position: position,
                            uti: rep.uti,
                            data: rep.data,
                            blobPath: nil,
                            byteSize: rep.data.count
                        )
                    }
                    return StagedCapture(
                        capture: capture,
                        hash: hash,
                        byteSize: capture.representations.reduce(0) { $0 + $1.data.count },
                        expiresAt: rules.expiry(for: capture, from: now),
                        prepared: prepared,
                        stagedBlobs: []
                    )
                }
                allStagedBlobs = []
            } else {
                (staged, allStagedBlobs) = try await Self.stageCaptures(
                    captures,
                    hashes: hashes,
                    existingHashes: existingHashes,
                    rules: rules,
                    now: now,
                    blobsURL: blobsURL
                )
            }

            do {
                let (ids, unusedBlobs) = try await dbPool.write { db -> ([Int64], [String]) in
                    var ids: [Int64] = []
                    ids.reserveCapacity(staged.count)
                    var unusedBlobs: [String] = []

                    for item in staged {
                        if let existing = try Clip.filter(Clip.Columns.contentHash == item.hash).fetchOne(db),
                            let id = existing.id
                        {
                            try db.execute(
                                sql: "UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ? WHERE id = ?",
                                arguments: [now, id]
                            )
                            unusedBlobs.append(contentsOf: item.stagedBlobs)
                            ids.append(id)
                            continue
                        }

                        guard let prepared = item.prepared else {
                            throw InsertRaceError.vanishedDuplicate
                        }

                        var clip = Clip(
                            id: nil,
                            kind: item.capture.kind,
                            content: item.capture.content,
                            byteSize: item.byteSize,
                            contentHash: item.hash,
                            sourceBundleId: item.capture.sourceBundleId,
                            sourceName: item.capture.sourceName,
                            language: item.capture.language,
                            ocrText: nil,
                            isPinned: false,
                            isMasked: item.capture.isMasked,
                            sensitivity: item.capture.sensitivity,
                            copyCount: 1,
                            createdAt: now,
                            lastSeenAt: now,
                            expiresAt: item.expiresAt
                        )
                        try clip.insert(db)
                        let clipId = clip.id ?? db.lastInsertedRowID

                        for rep in prepared {
                            try ClipContent(
                                clipId: clipId,
                                position: rep.position,
                                uti: rep.uti,
                                data: rep.data,
                                blobPath: rep.blobPath,
                                byteSize: rep.byteSize
                            ).insert(db)
                        }
                        ids.append(clipId)
                    }
                    return (ids, unusedBlobs)
                }

                await Self.unlinkBlobs(unusedBlobs, in: blobsURL)
                return ids
            } catch InsertRaceError.vanishedDuplicate where attempt == 0 {
                await Self.unlinkBlobs(allStagedBlobs, in: blobsURL)
                continue
            } catch {
                await Self.unlinkBlobs(allStagedBlobs, in: blobsURL)
                throw error
            }
        }

        return []
    }

    // MARK: Reads

    nonisolated public func recent(limit: Int = 200) async throws -> [ClipListItem] {
        try await dbPool.read { db in
            try ClipListItem.fetchAll(
                db,
                sql: """
                    SELECT \(ClipListItem.columns) FROM clip
                    ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC LIMIT ?
                    """,
                arguments: [limit]
            )
        }
    }

    /// The apps clips came from, most recently copied-from first, for the rail (docs/05-design.md).
    nonisolated public func sourceApps(limit: Int = 12) async throws -> [SourceApp] {
        try await dbPool.read { db in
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

    /// Structured search: bare words hit the FTS index; `app:`/`type:`/`pinned:`/`>7d`/`<2h`
    /// become predicates (docs/02-architecture.md). Parsed to a `SearchQuery`, then SQL is built
    /// with bound parameters. A terms-only query keeps the fast top-N-rowids path (<2ms at 100k).
    nonisolated public func search(
        _ raw: String,
        pinboardId: Int64? = nil,
        limit: Int = 200,
        now: Date = Date()
    ) async throws -> [ClipListItem] {
        var query = SearchQuery(parsing: raw)
        query.pinboardId = pinboardId
        let trimmedTerms = query.terms.trimmingCharacters(in: .whitespaces)

        if !query.hasFilters {
            if trimmedTerms.isEmpty { return try await recent(limit: limit) }
            return try await ftsOnly(trimmedTerms, limit: limit)
        }
        return try await filtered(query, terms: trimmedTerms, limit: limit, now: now)
    }

    nonisolated private func ftsOnly(_ terms: String, limit: Int) async throws -> [ClipListItem] {
        guard FTS5Pattern(matchingAllPrefixesIn: terms) != nil else { return [] }
        return try await dbPool.read { db in
            guard let pattern = FTS5Pattern(matchingAllPrefixesIn: terms) else { return [] }
            return try ClipListItem.fetchAll(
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

    nonisolated private func filtered(
        _ query: SearchQuery,
        terms: String,
        limit: Int,
        now: Date
    ) async throws -> [ClipListItem] {
        try await dbPool.read { db in
            var wheres: [String] = []
            var args: [DatabaseValueConvertible] = []

            if !terms.isEmpty, let pattern = FTS5Pattern(matchingAllPrefixesIn: terms) {
                wheres.append("clip.id IN (SELECT rowid FROM clip_fts WHERE clip_fts MATCH ?)")
                args.append(pattern)
            }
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

            let clause = wheres.isEmpty ? "1" : wheres.joined(separator: " AND ")
            args.append(limit)
            return try ClipListItem.fetchAll(
                db,
                sql: """
                    SELECT \(ClipListItem.columns) FROM clip
                    WHERE \(clause)
                    ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
                    LIMIT ?
                    """,
                arguments: StatementArguments(args)
            )
        }
    }

    nonisolated public func contents(of clipId: Int64) async throws -> [ClipContent] {
        try await dbPool.read { db in
            try ClipContent.filter(Column("clip_id") == clipId).order(Column("position")).fetchAll(db)
        }
    }

    /// The stored representations of a clip, in order, with their bytes loaded (inline or from a
    /// blob file). This is what PasteService writes back to the pasteboard.
    nonisolated public func payload(of clipId: Int64) async throws -> [(uti: String, data: Data)] {
        let rows = try await contents(of: clipId)
        guard rows.contains(where: { $0.data == nil && $0.blobPath != nil }) else {
            return rows.map { ($0.uti, $0.data ?? Data()) }
        }
        return try await Self.loadPayload(rows, blobsURL: blobsURL)
    }

    nonisolated public func count() async throws -> Int {
        try await dbPool.read { db in try Clip.fetchCount(db) }
    }

    /// Bytes on disk: the database file (plus WAL) and every blob. For the status bar.
    nonisolated public func storageBytes() async -> Int64 {
        let folder = blobsURL.deletingLastPathComponent()
        async let blobBytes: Int64 =
            (try? await dbPool.read { db in
                try Int64.fetchOne(
                    db,
                    sql: "SELECT COALESCE(SUM(byte_size), 0) FROM clip_content WHERE blob_path IS NOT NULL"
                ) ?? 0
            }) ?? 0
        async let dbBytes = Self.databaseFileBytes(in: folder)
        let (blobs, db) = await (blobBytes, dbBytes)
        return blobs + db
    }

    /// Updates the retention windows applied to future inserts. Existing `expires_at` values are
    /// left as they are; a rule change takes effect from the next copy, which is enough for v1.
    public func setRetention(_ rules: RetentionRules) {
        retention = rules
    }

    private func currentRetention() -> RetentionRules {
        retention
    }

    // MARK: Mutations

    nonisolated public func setPinned(_ isPinned: Bool, id: Int64) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "UPDATE clip SET is_pinned = ? WHERE id = ?", arguments: [isPinned, id])
        }
    }

    /// Deletes one clip and unlinks its blob files. `ON DELETE CASCADE` removes the content rows.
    nonisolated public func delete(id: Int64) async throws {
        let blobs = try await dbPool.write { db -> [String] in
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id = ? AND blob_path IS NOT NULL",
                arguments: [id]
            )
            try db.execute(sql: "DELETE FROM clip WHERE id = ?", arguments: [id])
            return paths
        }
        await Self.unlinkBlobs(blobs, in: blobsURL)
    }

    /// Writes OCR text for an image clip: sets `ocr_text` and fills `content` if it was empty, so the
    /// row shows the text and both FTS columns index it (the AFTER UPDATE trigger re-indexes).
    nonisolated public func setOCRText(_ text: String, id: Int64) async throws {
        try await dbPool.write { db in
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
    nonisolated public func clearHistory() async throws -> Int {
        let (deleted, blobs) = try await dbPool.write { db -> (Int, [String]) in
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
        await Self.unlinkBlobs(blobs, in: blobsURL)
        return deleted
    }

    @discardableResult
    nonisolated public func clearHistory(since cutoff: Date) async throws -> Int {
        let (deleted, blobs) = try await dbPool.write { db -> (Int, [String]) in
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
        await Self.unlinkBlobs(blobs, in: blobsURL)
        return deleted
    }

    // MARK: Pinboards

    nonisolated public func pinboards() async throws -> [Pinboard] {
        try await dbPool.read { db in try Pinboard.order(Column("sort_order"), Column("id")).fetchAll(db) }
    }

    @discardableResult
    nonisolated public func createPinboard(name: String, colour: String, icon: String?) async throws -> Int64 {
        try await dbPool.write { db in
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
    nonisolated public func deletePinboard(id: Int64) async throws {
        try await dbPool.write { db in try db.execute(sql: "DELETE FROM pinboard WHERE id = ?", arguments: [id]) }
    }

    nonisolated public func addToPinboard(clipId: Int64, pinboardId: Int64) async throws {
        try await dbPool.write { db in
            try db.execute(
                sql: """
                    INSERT OR IGNORE INTO pinboard_clip (pinboard_id, clip_id, sort_order)
                    VALUES (?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM pinboard_clip WHERE pinboard_id = ?))
                    """,
                arguments: [pinboardId, clipId, pinboardId]
            )
        }
    }

    nonisolated public func removeFromPinboard(clipId: Int64, pinboardId: Int64) async throws {
        try await dbPool.write { db in
            try db.execute(
                sql: "DELETE FROM pinboard_clip WHERE pinboard_id = ? AND clip_id = ?", arguments: [pinboardId, clipId])
        }
    }

    nonisolated public func pinboardIds(of clipId: Int64) async throws -> Set<Int64> {
        try await dbPool.read { db in
            Set(
                try Int64.fetchAll(
                    db, sql: "SELECT pinboard_id FROM pinboard_clip WHERE clip_id = ?", arguments: [clipId]))
        }
    }

    // MARK: Exclusion list

    nonisolated public func excludedApps() async throws -> [ExcludedApp] {
        try await dbPool.read { db in
            try ExcludedApp.order(Column("display_name")).fetchAll(db)
        }
    }

    nonisolated public func excludedBundleIds() async throws -> Set<String> {
        try await dbPool.read { db in
            Set(try String.fetchAll(db, sql: "SELECT bundle_id FROM excluded_app"))
        }
    }

    nonisolated public func addExcludedApp(bundleId: String, displayName: String) async throws {
        try await dbPool.write { db in
            try db.execute(
                sql:
                    "INSERT OR REPLACE INTO excluded_app (bundle_id, display_name, excluded_kinds) VALUES (?, ?, NULL)",
                arguments: [bundleId, displayName]
            )
        }
    }

    nonisolated public func removeExcludedApp(bundleId: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM excluded_app WHERE bundle_id = ?", arguments: [bundleId])
        }
    }

    // MARK: Retention

    /// Deletes expired, unpinned clips and their orphaned blob files. Returns rows deleted.
    /// `ON DELETE CASCADE` removes the `clip_content` rows; the blob files it points to are on
    /// disk, so their names are collected before the delete and unlinked afterwards.
    @discardableResult
    nonisolated public func sweepExpired(now: Date = Date()) async throws -> Int {
        let (deleted, orphanedBlobs) = try await dbPool.write { db -> (Int, [String]) in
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
        await Self.unlinkBlobs(orphanedBlobs, in: blobsURL)
        return deleted
    }

    // MARK: Off-actor blob I/O

    /// Small representations stay inline; large ones are staged atomically to `Blobs/` off-actor.
    private static func stageRepresentations(
        _ representations: [ClipCapture.Representation],
        blobsURL: URL
    ) async throws -> ([PreparedRepresentation], [String]) {
        guard representations.contains(where: { $0.data.count >= ClipContent.inlineThreshold }) else {
            let inline = representations.enumerated().map { position, rep in
                PreparedRepresentation(
                    position: position,
                    uti: rep.uti,
                    data: rep.data,
                    blobPath: nil,
                    byteSize: rep.data.count
                )
            }
            return (inline, [])
        }

        return try await Task.detached(priority: .userInitiated) {
            var prepared: [PreparedRepresentation] = []
            prepared.reserveCapacity(representations.count)
            var stagedBlobs: [String] = []
            do {
                for (position, rep) in representations.enumerated() {
                    if rep.data.count < ClipContent.inlineThreshold {
                        prepared.append(
                            PreparedRepresentation(
                                position: position,
                                uti: rep.uti,
                                data: rep.data,
                                blobPath: nil,
                                byteSize: rep.data.count
                            )
                        )
                    } else {
                        let name = "\(UUID().uuidString).bin"
                        try rep.data.write(to: blobsURL.appendingPathComponent(name), options: .atomic)
                        stagedBlobs.append(name)
                        prepared.append(
                            PreparedRepresentation(
                                position: position,
                                uti: rep.uti,
                                data: nil,
                                blobPath: name,
                                byteSize: rep.data.count
                            )
                        )
                    }
                }
                return (prepared, stagedBlobs)
            } catch {
                let fm = FileManager.default
                for name in stagedBlobs {
                    try? fm.removeItem(at: blobsURL.appendingPathComponent(name))
                }
                throw error
            }
        }.value
    }

    private static func stageCaptures(
        _ captures: [ClipCapture],
        hashes: [String],
        existingHashes: Set<String>,
        rules: RetentionRules,
        now: Date,
        blobsURL: URL
    ) async throws -> ([StagedCapture], [String]) {
        try await Task.detached(priority: .userInitiated) {
            var staged: [StagedCapture] = []
            staged.reserveCapacity(captures.count)
            var allStagedBlobs: [String] = []
            var seenLargeHashes = existingHashes

            do {
                for (index, capture) in captures.enumerated() {
                    let hash = hashes[index]
                    let byteSize = capture.representations.reduce(0) { $0 + $1.data.count }
                    let expiresAt = rules.expiry(for: capture, from: now)
                    let hasLarge = capture.representations.contains { $0.data.count >= ClipContent.inlineThreshold }

                    if hasLarge, seenLargeHashes.contains(hash) {
                        staged.append(
                            StagedCapture(
                                capture: capture,
                                hash: hash,
                                byteSize: byteSize,
                                expiresAt: expiresAt,
                                prepared: nil,
                                stagedBlobs: []
                            )
                        )
                        continue
                    }

                    if hasLarge {
                        seenLargeHashes.insert(hash)
                    }

                    var prepared: [PreparedRepresentation] = []
                    prepared.reserveCapacity(capture.representations.count)
                    var captureBlobs: [String] = []

                    for (position, rep) in capture.representations.enumerated() {
                        if rep.data.count < ClipContent.inlineThreshold {
                            prepared.append(
                                PreparedRepresentation(
                                    position: position,
                                    uti: rep.uti,
                                    data: rep.data,
                                    blobPath: nil,
                                    byteSize: rep.data.count
                                )
                            )
                        } else {
                            let name = "\(UUID().uuidString).bin"
                            try rep.data.write(to: blobsURL.appendingPathComponent(name), options: .atomic)
                            captureBlobs.append(name)
                            allStagedBlobs.append(name)
                            prepared.append(
                                PreparedRepresentation(
                                    position: position,
                                    uti: rep.uti,
                                    data: nil,
                                    blobPath: name,
                                    byteSize: rep.data.count
                                )
                            )
                        }
                    }

                    staged.append(
                        StagedCapture(
                            capture: capture,
                            hash: hash,
                            byteSize: byteSize,
                            expiresAt: expiresAt,
                            prepared: prepared,
                            stagedBlobs: captureBlobs
                        )
                    )
                }
                return (staged, allStagedBlobs)
            } catch {
                let fm = FileManager.default
                for name in allStagedBlobs {
                    try? fm.removeItem(at: blobsURL.appendingPathComponent(name))
                }
                throw error
            }
        }.value
    }

    private static func loadPayload(
        _ rows: [ClipContent],
        blobsURL: URL
    ) async throws -> [(uti: String, data: Data)] {
        try await Task.detached(priority: .userInitiated) {
            try rows.map { content in
                if let data = content.data {
                    return (content.uti, data)
                }
                guard let name = content.blobPath else { return (content.uti, Data()) }
                let data = try Data(contentsOf: blobsURL.appendingPathComponent(name))
                return (content.uti, data)
            }
        }.value
    }

    private static func unlinkBlobs(_ names: [String], in blobsURL: URL) async {
        guard !names.isEmpty else { return }
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            for name in names {
                try? fm.removeItem(at: blobsURL.appendingPathComponent(name))
            }
        }.value
    }

    private static func databaseFileBytes(in folder: URL) async -> Int64 {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var total: Int64 = 0
            for name in ["pano.sqlite", "pano.sqlite-wal"] {
                let path = folder.appendingPathComponent(name).path
                if let attrs = try? fm.attributesOfItem(atPath: path),
                    let size = attrs[.size] as? Int64
                {
                    total += size
                }
            }
            return total
        }.value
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
