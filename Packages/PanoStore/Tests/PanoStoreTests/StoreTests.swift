import Foundation
import GRDB
import Testing

@testable import PanoStore

private func tempStore() throws -> (Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-tests-\(UUID().uuidString)", isDirectory: true)
    return (try Store(folder: folder), folder)
}

private func text(_ s: String, bundle: String? = nil, name: String? = nil) -> ClipCapture {
    ClipCapture(
        kind: .text,
        content: s,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(s.utf8))],
        sourceBundleId: bundle,
        sourceName: name
    )
}

@Test func insertAndFetchRoundTrip() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("hello", bundle: "com.apple.Safari"))
    let rows = try await store.recent()
    #expect(rows.count == 1)
    #expect(rows[0].content == "hello")
    #expect(rows[0].sourceBundleId == "com.apple.Safari")
    #expect(rows[0].copyCount == 1)
}

@Test func duplicateBumpsCountInsteadOfInserting() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let first = try await store.insert(text("same"))
    let second = try await store.insert(text("same"))
    #expect(first == second)
    #expect(try await store.count() == 1)
    let rows = try await store.recent()
    #expect(rows[0].copyCount == 2)
}

@Test func fullTextSearchFindsContent() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("the quick brown fox"))
    try await store.insert(text("lazy dog"))
    #expect(try await store.search("quick").count == 1)
    #expect(try await store.search("qui").count == 1)  // prefix
    #expect(try await store.search("cat").isEmpty)
}

@Test func turkishDiacriticsAreFolded() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("görüntü şayfa"))
    #expect(try await store.search("goruntu").count == 1)
    #expect(try await store.search("sayfa").count == 1)
}

@Test func largeRepresentationGoesToBlobFile() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let big = Data(count: ClipContent.inlineThreshold + 10)
    let id = try await store.insert(
        ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: big)])
    )
    let contents = try await store.contents(of: id)
    #expect(contents.count == 1)
    #expect(contents[0].data == nil)
    #expect(contents[0].blobPath != nil)
    let onDisk = folder.appendingPathComponent("Blobs").appendingPathComponent(contents[0].blobPath!)
    #expect(FileManager.default.fileExists(atPath: onDisk.path))
}

@Test func smallRepresentationStaysInline() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let id = try await store.insert(text("inline me"))
    let contents = try await store.contents(of: id)
    #expect(contents[0].data != nil)
    #expect(contents[0].blobPath == nil)
}

@Test func sweepDeletesExpiredAndKeepsLive() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let past = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)  // inserted 40 days ago
    try await store.insert(text("old"), now: past)
    try await store.insert(text("fresh"))
    let deleted = try await store.sweepExpired()
    #expect(deleted == 1)
    let rows = try await store.recent()
    #expect(rows.count == 1)
    #expect(rows[0].content == "fresh")
}

@Test func sweepUnlinksOrphanedBlob() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let big = Data(count: ClipContent.inlineThreshold + 10)
    let past = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
    let id = try await store.insert(
        ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: big)]),
        now: past
    )
    let name = try await store.contents(of: id)[0].blobPath!
    let onDisk = folder.appendingPathComponent("Blobs").appendingPathComponent(name)
    #expect(FileManager.default.fileExists(atPath: onDisk.path))
    try await store.sweepExpired()
    #expect(!FileManager.default.fileExists(atPath: onDisk.path))
}

@Test func secretRetentionIsShorterThanText() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    // A secret copied two hours ago is already expired (1h rule); a plain text is not.
    let twoHoursAgo = Date(timeIntervalSinceNow: -2 * 60 * 60)
    var secret = text("sk-verysecret")
    secret.sensitivity = .secret
    try await store.insert(secret, now: twoHoursAgo)
    try await store.insert(text("normal"), now: twoHoursAgo)
    #expect(try await store.sweepExpired() == 1)
    #expect(try await store.recent()[0].content == "normal")
}

@Test func pinnedFloatsToTopAndSurvivesRetention() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let past = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
    let oldId = try await store.insert(text("old but pinned"), now: past)
    try await store.insert(text("fresh"))
    try await store.setPinned(true, id: oldId)

    // Pinned first regardless of last_seen.
    #expect(try await store.recent().first?.content == "old but pinned")
    // Pinned survives the retention sweep.
    #expect(try await store.sweepExpired() == 0)
    #expect(try await store.count() == 2)
}

@Test func deleteRemovesClipAndBlob() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let big = Data(count: ClipContent.inlineThreshold + 10)
    let id = try await store.insert(
        ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: big)])
    )
    let blob = folder.appendingPathComponent("Blobs")
        .appendingPathComponent(try await store.contents(of: id)[0].blobPath!)
    #expect(FileManager.default.fileExists(atPath: blob.path))
    try await store.delete(id: id)
    #expect(try await store.count() == 0)
    #expect(!FileManager.default.fileExists(atPath: blob.path))
}

@Test func clearHistoryKeepsPinned() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let keep = try await store.insert(text("pinned"))
    try await store.insert(text("a"))
    try await store.insert(text("b"))
    try await store.setPinned(true, id: keep)

    #expect(try await store.clearHistory() == 2)
    let rows = try await store.recent()
    #expect(rows.count == 1)
    #expect(rows[0].content == "pinned")
}

@Test func setRetentionAppliesToNewInserts() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    // Shrink "other" retention to 1 day, then insert something copied 2 days ago → already expired.
    var rules = RetentionRules()
    rules.other = 24 * 60 * 60
    await store.setRetention(rules)
    let twoDaysAgo = Date(timeIntervalSinceNow: -2 * 24 * 60 * 60)
    try await store.insert(text("stale under new rule"), now: twoDaysAgo)
    #expect(try await store.sweepExpired() == 1)
}

@Test func exclusionListRoundTrips() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.addExcludedApp(bundleId: "com.apple.Terminal", displayName: "Terminal")
    try await store.addExcludedApp(bundleId: "com.1password.1password", displayName: "1Password")
    #expect(try await store.excludedBundleIds() == ["com.apple.Terminal", "com.1password.1password"])
    #expect(try await store.excludedApps().map(\.displayName) == ["1Password", "Terminal"])  // ordered by name

    try await store.removeExcludedApp(bundleId: "com.apple.Terminal")
    #expect(try await store.excludedBundleIds() == ["com.1password.1password"])
}

@Test func ocrTextMakesImageSearchable() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let png = Data("fake-png".utf8)
    let id = try await store.insert(
        ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: png)])
    )
    // Before OCR, no text; not found.
    #expect(try await store.search("invoice").isEmpty)

    try await store.setOCRText("Invoice total 4242 TL", id: id)
    let hits = try await store.search("invoice")
    #expect(hits.count == 1)
    #expect(hits[0].id == id)
    #expect(hits[0].content == "Invoice total 4242 TL")  // content filled for the row
    #expect(try await store.search("type:image 4242").count == 1)
}

@Test func sourceAppsAreGroupedMostRecentFirst() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let t0 = Date(timeIntervalSince1970: 1_000)
    try await store.insert(text("a", bundle: "com.apple.Safari", name: "Safari"), now: t0)
    try await store.insert(text("b", bundle: "com.apple.Safari"), now: t0.addingTimeInterval(1))
    try await store.insert(text("c", bundle: "com.apple.finder", name: "Finder"), now: t0.addingTimeInterval(2))
    try await store.insert(text("no source"), now: t0.addingTimeInterval(3))
    let apps = try await store.sourceApps()
    #expect(apps.map(\.bundleId) == ["com.apple.finder", "com.apple.Safari"])
    #expect(apps.map(\.name) == ["Finder", "Safari"])
    #expect(apps.map(\.clipCount) == [1, 2])
}

@Test func sourceAppsMigrationBackfillsExistingClips() async throws {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-tests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let t0 = Date(timeIntervalSince1970: 1_000)
    do {
        let dbPath = folder.appendingPathComponent("pano.sqlite").path
        let dbQueue = try DatabaseQueue(path: dbPath)
        try Migrations.migrator().migrate(dbQueue, upTo: "v1.1-indexes")

        try dbQueue.write { db in
            var safari1 = Clip(
                id: nil, kind: .text, content: "s1", byteSize: 2, contentHash: "h1",
                sourceBundleId: "com.apple.Safari", sourceName: "Safari", language: nil, ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0, lastSeenAt: t0, expiresAt: nil
            )
            var safari2 = Clip(
                id: nil, kind: .text, content: "s2", byteSize: 2, contentHash: "h2",
                sourceBundleId: "com.apple.Safari", sourceName: nil, language: nil, ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0.addingTimeInterval(20), lastSeenAt: t0.addingTimeInterval(20), expiresAt: nil
            )
            var finder = Clip(
                id: nil, kind: .text, content: "f1", byteSize: 2, contentHash: "h3",
                sourceBundleId: "com.apple.finder", sourceName: "Finder", language: nil, ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0.addingTimeInterval(10), lastSeenAt: t0.addingTimeInterval(10), expiresAt: nil
            )
            var noSource = Clip(
                id: nil, kind: .text, content: "n1", byteSize: 2, contentHash: "h4",
                sourceBundleId: nil, sourceName: nil, language: nil, ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0.addingTimeInterval(30), lastSeenAt: t0.addingTimeInterval(30), expiresAt: nil
            )
            try safari1.insert(db)
            try safari2.insert(db)
            try finder.insert(db)
            try noSource.insert(db)
        }
        try dbQueue.close()
    }

    let store = try Store(folder: folder)
    let apps = try await store.sourceApps()
    #expect(apps.map(\.bundleId) == ["com.apple.Safari", "com.apple.finder"])
    #expect(apps.map(\.name) == ["Safari", "Finder"])
    #expect(apps.map(\.clipCount) == [2, 1])
}

@Test func sourceAppsDedupUpdateBumpsRecencyWithoutChangingCount() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let t0 = Date(timeIntervalSince1970: 1_000)
    try await store.insert(text("safari clip", bundle: "com.apple.Safari", name: "Safari"), now: t0)
    try await store.insert(
        text("finder clip", bundle: "com.apple.finder", name: "Finder"),
        now: t0.addingTimeInterval(5)
    )
    #expect(try await store.sourceApps().map(\.bundleId) == ["com.apple.finder", "com.apple.Safari"])

    // Re-copying Safari's clip updates last_seen_at without adding a new clip row.
    try await store.insert(
        text("safari clip", bundle: "com.apple.Safari", name: "Safari"),
        now: t0.addingTimeInterval(10)
    )
    let apps = try await store.sourceApps()
    #expect(apps.map(\.bundleId) == ["com.apple.Safari", "com.apple.finder"])
    #expect(apps.map(\.clipCount) == [1, 1])
}

@Test func sourceAppsDeletionRollsBackRecencyAndRemovesEmptyApps() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let t0 = Date(timeIntervalSince1970: 1_000)
    let safariOld = try await store.insert(text("s1", bundle: "com.apple.Safari", name: "Safari"), now: t0)
    let finderOnly = try await store.insert(
        text("f1", bundle: "com.apple.finder", name: "Finder"),
        now: t0.addingTimeInterval(5)
    )
    let safariNew = try await store.insert(
        text("s2", bundle: "com.apple.Safari", name: "Safari"),
        now: t0.addingTimeInterval(10)
    )
    let noSource = try await store.insert(text("anon"), now: t0.addingTimeInterval(15))

    #expect(try await store.sourceApps().map(\.bundleId) == ["com.apple.Safari", "com.apple.finder"])

    // Deleting a NULL source_bundle_id clip does not affect the summary table.
    try await store.delete(id: noSource)
    #expect(try await store.sourceApps().map(\.bundleId) == ["com.apple.Safari", "com.apple.finder"])

    // Deleting Safari's latest clip rolls its recency back to t0, behind Finder at t0 + 5.
    try await store.delete(id: safariNew)
    let afterLatestDelete = try await store.sourceApps()
    #expect(afterLatestDelete.map(\.bundleId) == ["com.apple.finder", "com.apple.Safari"])
    #expect(afterLatestDelete.map(\.clipCount) == [1, 1])

    // Deleting Finder's only clip removes Finder from the summary table.
    try await store.delete(id: finderOnly)
    let afterLastDelete = try await store.sourceApps()
    #expect(afterLastDelete.map(\.bundleId) == ["com.apple.Safari"])
    #expect(afterLastDelete.map(\.clipCount) == [1])

    // Deleting the remaining Safari clip leaves the summary table empty.
    try await store.delete(id: safariOld)
    #expect(try await store.sourceApps().isEmpty)
}

@Test func sourceAppsBulkClearMaintainsSurvivingApps() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let t0 = Date(timeIntervalSince1970: 1_000)
    let safariPinned = try await store.insert(text("s1", bundle: "com.apple.Safari", name: "Safari"), now: t0)
    try await store.insert(text("s2", bundle: "com.apple.Safari", name: "Safari"), now: t0.addingTimeInterval(10))
    try await store.insert(text("f1", bundle: "com.apple.finder", name: "Finder"), now: t0.addingTimeInterval(5))
    try await store.insert(text("anon"), now: t0.addingTimeInterval(12))
    try await store.setPinned(true, id: safariPinned)

    #expect(try await store.clearHistory() == 3)
    let apps = try await store.sourceApps()
    #expect(apps.map(\.bundleId) == ["com.apple.Safari"])
    #expect(apps.map(\.name) == ["Safari"])
    #expect(apps.map(\.clipCount) == [1])
}

@Test func pinboardMembershipFiltersAndProtectsFromClear() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let kept = try await store.insert(text("keep me"))
    try await store.insert(text("throw away"))
    let board = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: "briefcase")
    try await store.addToPinboard(clipId: kept, pinboardId: board)
    try await store.addToPinboard(clipId: kept, pinboardId: board)  // idempotent

    #expect(try await store.search("", pinboardId: board).map(\.id) == [kept])
    #expect(try await store.pinboardIds(of: kept) == [board])
    #expect(try await store.clearHistory() == 1)
    #expect(try await store.count() == 1)

    try await store.deletePinboard(id: board)
    #expect(try await store.pinboards().isEmpty)
    #expect(try await store.count() == 1)  // the clip survives the board
}

@Test func clearHistorySinceCutoffRemovesOnlyRecentUnpinned() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let twoHoursAgo = now.addingTimeInterval(-7200)
    let tenMinsAgo = now.addingTimeInterval(-600)

    try await store.insert(text("old"), now: twoHoursAgo)
    try await store.insert(text("recent"), now: tenMinsAgo)
    let pinnedRecent = try await store.insert(text("pinned recent"), now: tenMinsAgo)
    try await store.setPinned(true, id: pinnedRecent)

    let deleted = try await store.clearHistory(since: now.addingTimeInterval(-3600))
    #expect(deleted == 1)
    let contents = Set(try await store.recent().compactMap(\.content))
    #expect(contents == ["old", "pinned recent"])
}
