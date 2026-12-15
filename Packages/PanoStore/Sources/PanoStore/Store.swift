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
        let directoryAttributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: directoryAttributes
        )
        try FileManager.default.setAttributes(directoryAttributes, ofItemAtPath: folder.path)
        self.blobsURL = folder.appendingPathComponent("Blobs", isDirectory: true)
        try FileManager.default.createDirectory(
            at: blobsURL,
            withIntermediateDirectories: true,
            attributes: directoryAttributes
        )
        try FileManager.default.setAttributes(directoryAttributes, ofItemAtPath: blobsURL.path)

        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        self.dbPool = try DatabasePool(
            path: folder.appendingPathComponent("pano.sqlite").path,
            configuration: config
        )
        self.retention = retention
        try Migrations.migrator().migrate(dbPool)
    }

    // MARK: Insert with dedup

    /// Inserts a capture, or, when an identical payload already exists, bumps its
    /// `copy_count`, `last_seen_at`, and `expires_at` and returns the existing row's id.
    @discardableResult
    nonisolated public func insert(_ capture: ClipCapture, now: Date = Date()) async throws -> Int64 {
        let hash = Self.canonicalHash(capture)
        let rules = await currentRetention()
        let expiresAt = rules.expiry(for: capture, from: now)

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
                    sql: "UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ?, expires_at = ? WHERE id = ?",
                    arguments: [now, expiresAt, id]
                )
                return id
            }
            if let updatedId {
                return updatedId
            }
        }

        let (prepared, stagedBlobs) = try await Self.stageRepresentations(
            capture.representations,
            blobsURL: blobsURL
        )
        let byteSize = capture.representations.reduce(0) { $0 + $1.data.count }

        let result: (id: Int64, inserted: Bool)
        do {
            result = try await dbPool.write { db in
                if let existing = try Clip.filter(Clip.Columns.contentHash == hash).fetchOne(db),
                    let id = existing.id
                {
                    try db.execute(
                        sql: """
                            UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ?, expires_at = ? WHERE id = ?
                            """,
                        arguments: [now, expiresAt, id]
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
                                sql: """
                                    UPDATE clip SET copy_count = copy_count + 1, last_seen_at = ?, expires_at = ?
                                    WHERE id = ?
                                    """,
                                arguments: [now, item.expiresAt, id]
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
                sql:
                    "SELECT \(ClipListItem.columns) FROM clip ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC LIMIT ?",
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
                    SELECT source_bundle_id, source_name, clip_count
                    FROM source_app_summary
                    ORDER BY last_seen_at DESC
                    LIMIT ?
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
        sourceBundleId: String? = nil,
        limit: Int = 200,
        now: Date = Date()
    ) async throws -> [ClipListItem] {
        var query = SearchQuery(parsing: raw)
        query.pinboardId = pinboardId
        query.sourceBundleId = sourceBundleId
        let trimmedTerms = query.terms.trimmingCharacters(in: .whitespaces)

        if !query.hasFilters {
            if trimmedTerms.isEmpty { return try await recent(limit: limit) }
            return try await ftsOnly(trimmedTerms, limit: limit)
        }
        return try await filtered(query, terms: trimmedTerms, limit: limit, now: now)
    }

    private static let broadFTSThreshold = 2_000

    private enum TextMatch {
        case fts(FTS5Pattern)
        case like(String)
    }

    private static func textMatch(for terms: String) -> TextMatch? {
        guard !terms.isEmpty else { return nil }
        if let pattern = FTS5Pattern(matchingAllPrefixesIn: terms) {
            return .fts(pattern)
        }
        return .like("%\(escapeLike(terms))%")
    }

    private static func escapeLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private static func ftsOnlySQL(isBroad: Bool) -> String {
        if isBroad {
            """
            SELECT \(ClipListItem.columns) FROM clip INDEXED BY idx_clip_pinned_last_seen
            WHERE clip.id IN (SELECT rowid FROM clip_fts WHERE clip_fts MATCH ?)
            ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
            LIMIT ?
            """
        } else {
            """
            SELECT \(ClipListItem.columns) FROM clip
            WHERE clip.id IN (SELECT rowid FROM clip_fts WHERE clip_fts MATCH ?)
            ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
            LIMIT ?
            """
        }
    }

    private static let likeOnlySQL = """
        SELECT \(ClipListItem.columns) FROM clip
        WHERE clip.is_masked = 0 AND (clip.content LIKE ? ESCAPE '\\' OR clip.ocr_text LIKE ? ESCAPE '\\')
        ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
        LIMIT ?
        """

    nonisolated private func ftsOnly(_ terms: String, limit: Int) async throws -> [ClipListItem] {
        guard let match = Self.textMatch(for: terms) else { return [] }
        switch match {
        case .fts(let pattern):
            return try await dbPool.read { db in
                let isBroad =
                    try Int.fetchOne(
                        db,
                        sql: "SELECT 1 FROM clip_fts WHERE clip_fts MATCH ? LIMIT 1 OFFSET ?",
                        arguments: [pattern, Self.broadFTSThreshold]
                    ) != nil
                return try ClipListItem.fetchAll(
                    db,
                    sql: Self.ftsOnlySQL(isBroad: isBroad),
                    arguments: [pattern, limit]
                )
            }
        case .like(let likePattern):
            return try await dbPool.read { db in
                try ClipListItem.fetchAll(
                    db,
                    sql: Self.likeOnlySQL,
                    arguments: [likePattern, likePattern, limit]
                )
            }
        }
    }

    nonisolated private func filteredStatement(
        _ query: SearchQuery,
        terms: String,
        limit: Int,
        now: Date
    ) -> (sql: String, arguments: StatementArguments) {
        var wheres: [String] = []
        var args: [DatabaseValueConvertible] = []

        if let match = Self.textMatch(for: terms) {
            switch match {
            case .fts(let pattern):
                wheres.append("clip.id IN (SELECT rowid FROM clip_fts WHERE clip_fts MATCH ?)")
                args.append(pattern)
            case .like(let likePattern):
                wheres.append(
                    "clip.is_masked = 0 AND (clip.content LIKE ? ESCAPE '\\' OR clip.ocr_text LIKE ? ESCAPE '\\')"
                )
                args.append(likePattern)
                args.append(likePattern)
            }
        }
        if let sourceBundleId = query.sourceBundleId {
            wheres.append("clip.source_bundle_id = ?")
            args.append(sourceBundleId)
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
            wheres.append("clip.last_seen_at < ?")
            args.append(now.addingTimeInterval(-olderThan))
        }
        if let newerThan = query.newerThan {
            wheres.append("clip.last_seen_at > ?")
            args.append(now.addingTimeInterval(-newerThan))
        }

        let clause = wheres.isEmpty ? "1" : wheres.joined(separator: " AND ")
        args.append(limit)
        let sql = """
            SELECT \(ClipListItem.columns) FROM clip
            WHERE \(clause)
            ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC
            LIMIT ?
            """
        return (sql, StatementArguments(args))
    }

    nonisolated private func filtered(_ query: SearchQuery, terms: String, limit: Int, now: Date) async throws
        -> [ClipListItem]
    {
        let (sql, arguments) = filteredStatement(query, terms: terms, limit: limit, now: now)
        return try await dbPool.read { db in
            try ClipListItem.fetchAll(db, sql: sql, arguments: arguments)
        }
    }

    /// Returns SQLite `EXPLAIN QUERY PLAN` detail lines for the query `search` would execute.
    nonisolated func explainSearch(
        _ raw: String,
        pinboardId: Int64? = nil,
        sourceBundleId: String? = nil,
        limit: Int = 200,
        now: Date = Date()
    ) async throws -> [String] {
        var query = SearchQuery(parsing: raw)
        query.pinboardId = pinboardId
        query.sourceBundleId = sourceBundleId
        let trimmedTerms = query.terms.trimmingCharacters(in: .whitespaces)

        if !query.hasFilters {
            if trimmedTerms.isEmpty {
                let sql =
                    "SELECT \(ClipListItem.columns) FROM clip "
                    + "ORDER BY clip.is_pinned DESC, clip.last_seen_at DESC LIMIT ?"
                let arguments = StatementArguments([limit])
                return try await dbPool.read { db in
                    try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: arguments)
                        .compactMap { $0["detail"] as String? }
                }
            }
            guard let match = Self.textMatch(for: trimmedTerms) else { return [] }
            switch match {
            case .fts(let pattern):
                return try await dbPool.read { db in
                    let isBroad =
                        try Int.fetchOne(
                            db,
                            sql: "SELECT 1 FROM clip_fts WHERE clip_fts MATCH ? LIMIT 1 OFFSET ?",
                            arguments: [pattern, Self.broadFTSThreshold]
                        ) != nil
                    let sql = Self.ftsOnlySQL(isBroad: isBroad)
                    return try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: [pattern, limit])
                        .compactMap { $0["detail"] as String? }
                }
            case .like(let likePattern):
                return try await dbPool.read { db in
                    try Row.fetchAll(
                        db,
                        sql: "EXPLAIN QUERY PLAN \(Self.likeOnlySQL)",
                        arguments: [likePattern, likePattern, limit]
                    ).compactMap { $0["detail"] as String? }
                }
            }
        }

        let statement = filteredStatement(query, terms: trimmedTerms, limit: limit, now: now)
        return try await dbPool.read { db in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(statement.sql)", arguments: statement.arguments)
                .compactMap { $0["detail"] as String? }
        }
    }

    nonisolated public func contents(of clipId: Int64) async throws -> [ClipContent] {
        try await dbPool.read { db in
            try ClipContent.filter(Column("clip_id") == clipId).order(Column("position")).fetchAll(db)
        }
    }

    nonisolated public func contents(of clipId: Int64, utis: Set<String>) async throws -> [ClipContent] {
        guard !utis.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: utis.count).joined(separator: ", ")
        var args: [DatabaseValueConvertible] = [clipId]
        for uti in utis.sorted() { args.append(uti) }
        let arguments: StatementArguments = StatementArguments(args)
        return try await dbPool.read { db in
            try ClipContent.fetchAll(
                db,
                sql: """
                    SELECT * FROM clip_content
                    WHERE clip_id = ? AND uti IN (\(placeholders))
                    ORDER BY position
                    """,
                arguments: arguments
            )
        }
    }

    /// The stored representations of a clip, in order, with their bytes loaded (inline or from a
    /// blob file). This is what PasteService writes back to the pasteboard.
    nonisolated public func payload(of clipId: Int64) async throws -> [(uti: String, data: Data)] {
        try await Self.loadPayload(contents(of: clipId), blobsURL: blobsURL)
    }

    /// The stored representations of a clip matching `utis`, in stored `position` order. Only
    /// matching rows are fetched from SQLite and loaded from disk.
    nonisolated public func payload(of clipId: Int64, utis: Set<String>) async throws -> [(uti: String, data: Data)] {
        try await Self.loadPayload(contents(of: clipId, utis: utis), blobsURL: blobsURL)
    }

    /// The first stored representation of a clip matching any UTI in `utis`, in stored `position`
    /// order. Reads at most one row from SQLite and at most one blob from disk.
    nonisolated public func firstPayload(of clipId: Int64, utis: Set<String>) async throws -> (uti: String, data: Data)?
    {
        guard !utis.isEmpty else { return nil }
        let placeholders = Array(repeating: "?", count: utis.count).joined(separator: ", ")
        var args: [DatabaseValueConvertible] = [clipId]
        for uti in utis.sorted() { args.append(uti) }
        let arguments: StatementArguments = StatementArguments(args)
        let content = try await dbPool.read { db in
            try ClipContent.fetchOne(
                db,
                sql: """
                    SELECT * FROM clip_content
                    WHERE clip_id = ? AND uti IN (\(placeholders))
                    ORDER BY position
                    LIMIT 1
                    """,
                arguments: arguments
            )
        }
        guard let content else { return nil }
        return try await Self.loadPayload([content], blobsURL: blobsURL).first
    }

    /// The first stored representation of a clip matching `uti`, in stored `position` order.
    /// Reads at most one row from SQLite and at most one blob from disk.
    nonisolated public func firstPayload(of clipId: Int64, uti: String) async throws -> (uti: String, data: Data)? {
        let content = try await dbPool.read { db in
            try ClipContent.fetchOne(
                db,
                sql: """
                    SELECT * FROM clip_content
                    WHERE clip_id = ? AND uti = ?
                    ORDER BY position
                    LIMIT 1
                    """,
                arguments: [clipId, uti]
            )
        }
        guard let content else { return nil }
        return try await Self.loadPayload([content], blobsURL: blobsURL).first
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

    /// Updates the retention windows and recalculates `expires_at` for existing clips from their
    /// `last_seen_at` timestamp (docs/03-data-model.md).
    public func setRetention(_ rules: RetentionRules) async throws {
        retention = rules
        let secretMod = Self.sqliteSecondsModifier(rules.secret)
        let imageMod = Self.sqliteSecondsModifier(rules.image)
        let otherMod = Self.sqliteSecondsModifier(rules.other)
        try await dbPool.write { db in
            try db.execute(
                sql: """
                    UPDATE clip
                    SET expires_at = CASE
                        WHEN sensitivity != 'none' THEN
                            CASE WHEN typeof(last_seen_at) = 'text'
                                THEN strftime('%Y-%m-%d %H:%M:%f', last_seen_at, ?)
                                ELSE last_seen_at + ?
                            END
                        WHEN kind = 'image' THEN
                            CASE WHEN typeof(last_seen_at) = 'text'
                                THEN strftime('%Y-%m-%d %H:%M:%f', last_seen_at, ?)
                                ELSE last_seen_at + ?
                            END
                        ELSE
                            CASE WHEN typeof(last_seen_at) = 'text'
                                THEN strftime('%Y-%m-%d %H:%M:%f', last_seen_at, ?)
                                ELSE last_seen_at + ?
                            END
                    END
                    """,
                arguments: [secretMod, rules.secret, imageMod, rules.image, otherMod, rules.other]
            )
        }
    }

    private static func sqliteSecondsModifier(_ seconds: TimeInterval) -> String {
        "\(seconds) seconds"
    }

    private func currentRetention() -> RetentionRules {
        retention
    }

    // MARK: Mutations

    nonisolated public func setPinned(_ isPinned: Bool, id: Int64) async throws {
        try await dbPool.write { db in
            if isPinned {
                try db.execute(sql: "UPDATE clip SET is_pinned = 1 WHERE id = ? AND is_masked = 0", arguments: [id])
            } else {
                try db.execute(sql: "UPDATE clip SET is_pinned = 0 WHERE id = ?", arguments: [id])
            }
        }
    }

    /// Deletes one clip and unlinks its blob files. `ON DELETE CASCADE` removes the content rows.
    nonisolated public func delete(id: Int64) async throws {
        let (deleted, blobs) = try await dbPool.write { db -> (Int, [String]) in
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id = ? AND blob_path IS NOT NULL",
                arguments: [id]
            )
            try db.execute(sql: "DELETE FROM clip WHERE id = ?", arguments: [id])
            let count = db.changesCount
            if count > 0 {
                try db.execute(sql: "INSERT INTO clip_fts(clip_fts) VALUES('optimize')")
            }
            return (count, paths)
        }
        await Self.unlinkBlobs(blobs, in: blobsURL)
        if deleted > 0 {
            await truncateWAL()
        }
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
        try await deleteUnpinnedClips()
    }

    @discardableResult
    nonisolated public func clearHistory(since cutoff: Date) async throws -> Int {
        try await deleteUnpinnedClips(where: "last_seen_at >= ?", arguments: [cutoff])
    }

    nonisolated private func deleteUnpinnedClips(
        where extraPredicate: String? = nil,
        arguments: StatementArguments = []
    ) async throws -> Int {
        var predicates = ["is_pinned = 0", "id NOT IN (SELECT clip_id FROM pinboard_clip)"]
        if let extraPredicate {
            predicates.insert("(\(extraPredicate))", at: 0)
        }
        let whereClause = predicates.joined(separator: " AND ")
        let (deleted, blobs) = try await dbPool.write { db -> (Int, [String]) in
            let ids = try Int64.fetchAll(
                db,
                sql: "SELECT id FROM clip WHERE \(whereClause)",
                arguments: arguments
            )
            guard !ids.isEmpty else { return (0, []) }
            let list = ids.map { "\($0)" }.joined(separator: ",")
            let paths = try String.fetchAll(
                db,
                sql: "SELECT blob_path FROM clip_content WHERE clip_id IN (\(list)) AND blob_path IS NOT NULL"
            )
            try db.execute(sql: "DELETE FROM clip WHERE id IN (\(list))")
            try db.execute(sql: "INSERT INTO clip_fts(clip_fts) VALUES('optimize')")
            return (ids.count, paths)
        }
        await Self.unlinkBlobs(blobs, in: blobsURL)
        if deleted > 0 {
            await truncateWAL()
        }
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
                    SELECT ?, id, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM pinboard_clip WHERE pinboard_id = ?)
                    FROM clip
                    WHERE id = ? AND is_masked = 0
                    """,
                arguments: [pinboardId, pinboardId, clipId]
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

    nonisolated public func addExcludedApp(
        bundleId: String,
        displayName: String,
        excludedKinds: Set<Clip.Kind>? = nil
    ) async throws {
        let encodedKinds = ExcludedApp.encodeKinds(excludedKinds)
        try await dbPool.write { db in
            try db.execute(
                sql:
                    "INSERT OR REPLACE INTO excluded_app (bundle_id, display_name, excluded_kinds) VALUES (?, ?, ?)",
                arguments: [bundleId, displayName, encodedKinds]
            )
        }
    }

    nonisolated public func updateExcludedKinds(bundleId: String, excludedKinds: Set<Clip.Kind>?) async throws {
        let encodedKinds = ExcludedApp.encodeKinds(excludedKinds)
        try await dbPool.write { db in
            try db.execute(
                sql: "UPDATE excluded_app SET excluded_kinds = ? WHERE bundle_id = ?",
                arguments: [encodedKinds, bundleId]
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
        try await deleteUnpinnedClips(where: "expires_at IS NOT NULL AND expires_at < ?", arguments: [now])
    }

    /// Truncates the WAL file after deletions so removed clip data cannot be recovered from
    /// uncheckpointed frames. The barrier waits for running reads, which would otherwise keep the
    /// old frames alive. A busy or failed checkpoint is logged without failing the delete.
    nonisolated private func truncateWAL() async {
        do {
            let busy = try await dbPool.barrierWriteWithoutTransaction { db in
                try Int.fetchOne(db, sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            }
            if let busy, busy != 0 {
                NSLog("Pano: WAL checkpoint busy after delete")
            }
        } catch {
            NSLog("Pano: WAL checkpoint failed after delete: \(error)")
        }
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
        guard rows.contains(where: { $0.data == nil && $0.blobPath != nil }) else {
            return rows.map { ($0.uti, $0.data ?? Data()) }
        }
        return try await Task.detached(priority: .userInitiated) {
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
