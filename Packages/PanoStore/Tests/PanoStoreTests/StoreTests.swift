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

private func largeImage(_ byte: UInt8) -> ClipCapture {
    let big = Data(repeating: byte, count: ClipContent.inlineThreshold + 10)
    return ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: big)])
}

private func blobURL(for clipId: Int64, in store: Store, folder: URL) async throws -> URL {
    let contents = try await store.contents(of: clipId)
    let name = try #require(contents.first?.blobPath)
    return folder.appendingPathComponent("Blobs").appendingPathComponent(name)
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
    try await store.setRetention(rules)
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

@Test func excludedKindsRoundTripAndUpdate() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    #expect(ExcludedApp.encodeKinds(nil) == nil)
    #expect(ExcludedApp.encodeKinds([]) == nil)
    #expect(ExcludedApp.encodeKinds([.image, .file]) == #"["file","image"]"#)
    #expect(ExcludedApp.decodeKinds(nil) == nil)
    #expect(ExcludedApp.decodeKinds("") == nil)
    #expect(ExcludedApp.decodeKinds("[]") == nil)
    #expect(ExcludedApp.decodeKinds(#"["image","url"]"#) == [.image, .url])

    try await store.addExcludedApp(bundleId: "com.1password.1password", displayName: "1Password")
    try await store.addExcludedApp(
        bundleId: "com.figma.Desktop",
        displayName: "Figma",
        excludedKinds: [.image, .file]
    )

    let apps = try await store.excludedApps()
    let onePassword = try #require(apps.first { $0.bundleId == "com.1password.1password" })
    #expect(onePassword.excludedKinds == nil)
    #expect(onePassword.excludesAllKinds)
    #expect(Clip.Kind.allCases.allSatisfy { onePassword.excludes($0) })

    let figma = try #require(apps.first { $0.bundleId == "com.figma.Desktop" })
    #expect(figma.excludedKinds == [.image, .file])
    #expect(!figma.excludesAllKinds)
    #expect(figma.excludes(.image))
    #expect(figma.excludes(.file))
    #expect(!figma.excludes(.text))

    try await store.updateExcludedKinds(bundleId: "com.figma.Desktop", excludedKinds: [.url])
    let updated = try #require(try await store.excludedApps().first { $0.bundleId == "com.figma.Desktop" })
    #expect(updated.excludedKinds == [.url])
    #expect(updated.excludes(.url))
    #expect(!updated.excludes(.image))

    try await store.updateExcludedKinds(bundleId: "com.figma.Desktop", excludedKinds: [])
    let reset = try #require(try await store.excludedApps().first { $0.bundleId == "com.figma.Desktop" })
    #expect(reset.excludedKinds == nil)
    #expect(reset.excludesAllKinds)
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

        try await dbQueue.write { db in
            var safari1 = Clip(
                id: nil, kind: .text, content: "s1", byteSize: 2, contentHash: "h1",
                sourceBundleId: "com.apple.Safari", sourceName: "Safari", ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0, lastSeenAt: t0, expiresAt: nil
            )
            var safari2 = Clip(
                id: nil, kind: .text, content: "s2", byteSize: 2, contentHash: "h2",
                sourceBundleId: "com.apple.Safari", sourceName: nil, ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0.addingTimeInterval(20), lastSeenAt: t0.addingTimeInterval(20), expiresAt: nil
            )
            var finder = Clip(
                id: nil, kind: .text, content: "f1", byteSize: 2, contentHash: "h3",
                sourceBundleId: "com.apple.finder", sourceName: "Finder", ocrText: nil,
                isPinned: false, isMasked: false, sensitivity: .none, copyCount: 1,
                createdAt: t0.addingTimeInterval(10), lastSeenAt: t0.addingTimeInterval(10), expiresAt: nil
            )
            var noSource = Clip(
                id: nil, kind: .text, content: "n1", byteSize: 2, contentHash: "h4",
                sourceBundleId: nil, sourceName: nil, ocrText: nil,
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

@Test func ftsSearchRanksPinnedAndRecopiedClipsAbove205NewerMatches() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let base = Date(timeIntervalSince1970: 1_700_000_000)
    let pinnedId = try await store.insert(text("func pinnedOriginal()"), now: base)
    try await store.setPinned(true, id: pinnedId)

    let recopiedId = try await store.insert(text("func recopiedOriginal()"), now: base.addingTimeInterval(1))

    var newer: [ClipCapture] = []
    newer.reserveCapacity(205)
    for i in 1...205 {
        newer.append(text("func newerSnippet\(i)()"))
    }
    try await store.insertAll(newer, now: base.addingTimeInterval(100))

    // Re-copy rowid 2 after the 205 newer clips so its last_seen_at is newest.
    let bumpedId = try await store.insert(text("func recopiedOriginal()"), now: base.addingTimeInterval(200))
    #expect(bumpedId == recopiedId)

    let hits = try await store.search("func", limit: 200)
    #expect(hits.count == 200)
    #expect(hits[0].id == pinnedId)
    #expect(hits[1].id == recopiedId)
}

@Test func broadFtsSearchRanksPinnedAndRecopiedClipsFirst() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let base = Date(timeIntervalSince1970: 1_700_000_000)
    let pinnedId = try await store.insert(text("func broadPinned()"), now: base)
    try await store.setPinned(true, id: pinnedId)

    let recopiedId = try await store.insert(text("func broadRecopied()"), now: base.addingTimeInterval(1))

    var newer: [ClipCapture] = []
    newer.reserveCapacity(2_050)
    for i in 1...2_050 {
        newer.append(text("func broadItem\(i)()"))
    }
    try await store.insertAll(newer, now: base.addingTimeInterval(100))
    try await store.insert(text("func broadRecopied()"), now: base.addingTimeInterval(200))

    let hits = try await store.search("func", limit: 200)
    #expect(hits.count == 200)
    #expect(hits[0].id == pinnedId)
    #expect(hits[1].id == recopiedId)
}

@Test func symbolQueriesUseEscapedLikeFallbackWithoutDroppingFilter() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let codeArrow = ClipCapture(
        kind: .code,
        content: "func map() -> Int",
        representations: [.init(uti: "public.utf8-plain-text", data: Data("func map() -> Int".utf8))]
    )
    let codePlain = ClipCapture(
        kind: .code,
        content: "let value = 42",
        representations: [.init(uti: "public.utf8-plain-text", data: Data("let value = 42".utf8))]
    )
    let textArrow = text("step 1 -> step 2")
    let tripleEquals = text("if a === b")
    let wildcards = text("literal %_\\ pattern")
    let decoy = text("literal X_\\ pattern")
    var maskedSecret = text("sk-secret -> hidden")
    maskedSecret.sensitivity = .secret
    maskedSecret.isMasked = true

    try await store.insert(codeArrow)
    try await store.insert(codePlain)
    try await store.insert(textArrow)
    try await store.insert(tripleEquals)
    try await store.insert(wildcards)
    try await store.insert(decoy)
    try await store.insert(maskedSecret)

    let arrowHits = Set(try await store.search("->").compactMap(\.content))
    #expect(arrowHits == ["func map() -> Int", "step 1 -> step 2"])

    let equalsHits = try await store.search("===").compactMap(\.content)
    #expect(equalsHits == ["if a === b"])

    let filteredArrowHits = try await store.search("type:code ->").compactMap(\.content)
    #expect(filteredArrowHits == ["func map() -> Int"])

    let wildcardHits = try await store.search("%_\\").compactMap(\.content)
    #expect(wildcardHits == ["literal %_\\ pattern"])
}

@Test func shorteningRetentionImmediatelyExpiresExistingClips() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let threeDaysAgo = now.addingTimeInterval(-3 * 86_400)
    let twoHoursAgo = now.addingTimeInterval(-2 * 3_600)

    try await store.insert(text("three day text"), now: threeDaysAgo)
    let pinnedId = try await store.insert(text("pinned three day text"), now: threeDaysAgo)
    try await store.setPinned(true, id: pinnedId)

    let boardClipId = try await store.insert(text("board three day text"), now: threeDaysAgo)
    let boardId = try await store.createPinboard(name: "Keep", colour: "#2A6DF0", icon: nil)
    try await store.addToPinboard(clipId: boardClipId, pinboardId: boardId)

    let imageCapture = ClipCapture(
        kind: .image,
        content: nil,
        representations: [.init(uti: "public.png", data: Data("png".utf8))]
    )
    try await store.insert(imageCapture, now: threeDaysAgo)

    var secretCapture = text("sk-shortened-secret")
    secretCapture.sensitivity = .secret
    try await store.insert(secretCapture, now: twoHoursAgo)

    // With default 30d text / 7d image retention, only the 2h secret is expired.
    #expect(try await store.sweepExpired(now: now) == 1)

    // Shorten text and image retention to 1 day; existing 3-day unpinned clips should expire immediately.
    var tighter = RetentionRules()
    tighter.other = 86_400
    tighter.image = 86_400
    try await store.setRetention(tighter)

    #expect(try await store.sweepExpired(now: now) == 2)
    let remaining = Set(try await store.recent().compactMap(\.content))
    #expect(remaining == ["pinned three day text", "board three day text"])
}

@Test func recopyingClipExtendsExpiresAt() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let twentyNineDaysAgo = now.addingTimeInterval(-29 * 86_400)
    let fiveDaysLater = now.addingTimeInterval(5 * 86_400)

    // Inserted 29 days ago (30-day default retention -> expires in 1 day).
    try await store.insert(text("still useful"), now: twentyNineDaysAgo)
    try await store.insert(text("forgotten"), now: twentyNineDaysAgo)

    // Re-copy "still useful" today so its expires_at extends to now + 30 days.
    try await store.insert(text("still useful"), now: now)

    #expect(try await store.sweepExpired(now: fiveDaysLater) == 1)
    let remaining = try await store.recent().compactMap(\.content)
    #expect(remaining == ["still useful"])
}

@Test func clearHistoryUnlinksUnpinnedBlobsAndKeepsProtected() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let unpinnedId = try await store.insert(largeImage(1))
    let pinnedId = try await store.insert(largeImage(2))
    let pinboardId = try await store.insert(largeImage(3))
    try await store.setPinned(true, id: pinnedId)
    let board = try await store.createPinboard(name: "Saved", colour: "#2A6DF0", icon: "pin")
    try await store.addToPinboard(clipId: pinboardId, pinboardId: board)

    let unpinnedBlob = try await blobURL(for: unpinnedId, in: store, folder: folder)
    let pinnedBlob = try await blobURL(for: pinnedId, in: store, folder: folder)
    let pinboardBlob = try await blobURL(for: pinboardId, in: store, folder: folder)
    #expect(FileManager.default.fileExists(atPath: unpinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: pinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: pinboardBlob.path))

    #expect(try await store.clearHistory() == 1)
    #expect(try await store.count() == 2)
    #expect(!FileManager.default.fileExists(atPath: unpinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: pinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: pinboardBlob.path))
}

@Test func clearHistorySinceCutoffUnlinksRecentUnpinnedBlobsAndKeepsProtected() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let twoHoursAgo = now.addingTimeInterval(-7200)
    let tenMinsAgo = now.addingTimeInterval(-600)

    let olderId = try await store.insert(largeImage(1), now: twoHoursAgo)
    let recentUnpinnedId = try await store.insert(largeImage(2), now: tenMinsAgo)
    let recentPinnedId = try await store.insert(largeImage(3), now: tenMinsAgo)
    let recentPinboardId = try await store.insert(largeImage(4), now: tenMinsAgo)
    try await store.setPinned(true, id: recentPinnedId)
    let board = try await store.createPinboard(name: "Saved", colour: "#2A6DF0", icon: "pin")
    try await store.addToPinboard(clipId: recentPinboardId, pinboardId: board)

    let olderBlob = try await blobURL(for: olderId, in: store, folder: folder)
    let recentUnpinnedBlob = try await blobURL(for: recentUnpinnedId, in: store, folder: folder)
    let recentPinnedBlob = try await blobURL(for: recentPinnedId, in: store, folder: folder)
    let recentPinboardBlob = try await blobURL(for: recentPinboardId, in: store, folder: folder)
    #expect(FileManager.default.fileExists(atPath: olderBlob.path))
    #expect(FileManager.default.fileExists(atPath: recentUnpinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: recentPinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: recentPinboardBlob.path))

    #expect(try await store.clearHistory(since: now.addingTimeInterval(-3600)) == 1)
    #expect(try await store.count() == 3)
    #expect(!FileManager.default.fileExists(atPath: recentUnpinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: olderBlob.path))
    #expect(FileManager.default.fileExists(atPath: recentPinnedBlob.path))
    #expect(FileManager.default.fileExists(atPath: recentPinboardBlob.path))
}

@Test func filteredPayloadPreservesPositionOrder() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let html = Data("<p>hello</p>".utf8)
    let plain = Data("hello".utf8)
    let rtf = Data("{\\rtf1 hello}".utf8)
    let png = Data("fake-png".utf8)
    let id = try await store.insert(
        ClipCapture(
            kind: .richtext,
            content: "hello",
            representations: [
                .init(uti: "public.html", data: html),
                .init(uti: "public.utf8-plain-text", data: plain),
                .init(uti: "public.rtf", data: rtf),
                .init(uti: "public.png", data: png),
            ]
        )
    )

    let rich = try await store.payload(of: id, utis: ["public.rtf", "public.html"])
    #expect(rich.map(\.uti) == ["public.html", "public.rtf"])
    #expect(rich.map(\.data) == [html, rtf])

    #expect(try await store.payload(of: id, utis: []).isEmpty)
    #expect(try await store.payload(of: id, utis: ["public.jpeg"]).isEmpty)

    let firstRich = try await store.firstPayload(of: id, utis: ["public.rtf", "public.html"])
    #expect(firstRich?.uti == "public.html")
    #expect(firstRich?.data == html)
    #expect(try await store.firstPayload(of: id, utis: []) == nil)

    let single = try await store.firstPayload(of: id, uti: "public.rtf")
    #expect(single?.uti == "public.rtf")
    #expect(single?.data == rtf)
    #expect(try await store.firstPayload(of: id, uti: "public.jpeg") == nil)

    // Full payload remains unchanged and preserves every representation in stored order.
    let full = try await store.payload(of: id)
    #expect(full.map(\.uti) == ["public.html", "public.utf8-plain-text", "public.rtf", "public.png"])
}

@Test func filteredPayloadSkipsUnrelatedDiskBlobs() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let tiffBlob = Data(repeating: 0xAA, count: ClipContent.inlineThreshold + 4096)
    let pngBlob = Data(repeating: 0xBB, count: ClipContent.inlineThreshold + 1024)
    let plain = Data("caption".utf8)

    let id = try await store.insert(
        ClipCapture(
            kind: .image,
            content: "caption",
            representations: [
                .init(uti: "public.tiff", data: tiffBlob),
                .init(uti: "public.png", data: pngBlob),
                .init(uti: "public.utf8-plain-text", data: plain),
            ]
        )
    )

    // Delete the unrelated TIFF blob on disk to prove filtered reads never touch it.
    let contents = try await store.contents(of: id)
    let tiffBlobName = try #require(contents.first(where: { $0.uti == "public.tiff" })?.blobPath)
    try FileManager.default.removeItem(
        at: folder.appendingPathComponent("Blobs").appendingPathComponent(tiffBlobName)
    )

    var fullPayloadFailed = false
    do {
        _ = try await store.payload(of: id)
    } catch {
        fullPayloadFailed = true
    }
    #expect(fullPayloadFailed)

    let plainMulti = try await store.payload(of: id, utis: ["public.utf8-plain-text"])
    #expect(plainMulti.count == 1)
    #expect(plainMulti[0].uti == "public.utf8-plain-text")
    #expect(plainMulti[0].data == plain)

    let plainSingle = try await store.firstPayload(of: id, uti: "public.utf8-plain-text")
    #expect(plainSingle?.uti == "public.utf8-plain-text")
    #expect(plainSingle?.data == plain)

    let pngOnly = try await store.firstPayload(of: id, utis: ["public.png", "public.jpeg"])
    #expect(pngOnly?.uti == "public.png")
    #expect(pngOnly?.data == pngBlob)
}

private func databaseFilesContain(_ marker: String, in folder: URL) throws -> Bool {
    let needle = Data(marker.utf8)
    for name in ["pano.sqlite", "pano.sqlite-wal"] {
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        let bytes = try Data(contentsOf: url)
        if bytes.range(of: needle) != nil {
            return true
        }
    }
    return false
}

@Test func deletePurgesPlaintextFromDatabaseAndWAL() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let marker = "panosecretdelete\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""))"
    let id = try await store.insert(text(marker))
    #expect(try databaseFilesContain(marker, in: folder))

    try await store.delete(id: id)
    #expect(try !databaseFilesContain(marker, in: folder))
}

@Test func clearHistoryPurgesPlaintextFromDatabaseAndWAL() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let marker = "panosecretclear\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""))"
    let pinnedId = try await store.insert(text("pinned survivor"))
    try await store.setPinned(true, id: pinnedId)
    try await store.insert(text(marker))
    #expect(try databaseFilesContain(marker, in: folder))

    #expect(try await store.clearHistory() == 1)
    #expect(try !databaseFilesContain(marker, in: folder))
    #expect(try await store.recent().map(\.content) == ["pinned survivor"])
}

@Test func clearHistorySincePurgesPlaintextFromDatabaseAndWAL() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let marker = "panosecretsince\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""))"
    try await store.insert(text("older survivor"), now: now.addingTimeInterval(-7200))
    try await store.insert(text(marker), now: now.addingTimeInterval(-600))
    #expect(try databaseFilesContain(marker, in: folder))

    #expect(try await store.clearHistory(since: now.addingTimeInterval(-3600)) == 1)
    #expect(try !databaseFilesContain(marker, in: folder))
    #expect(try await store.recent().map(\.content) == ["older survivor"])
}

@Test func sweepExpiredPurgesPlaintextFromDatabaseAndWAL() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let marker = "panosecretsweep\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""))"
    let past = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
    try await store.insert(text(marker), now: past)
    try await store.insert(text("fresh survivor"))
    #expect(try databaseFilesContain(marker, in: folder))

    #expect(try await store.sweepExpired() == 1)
    #expect(try !databaseFilesContain(marker, in: folder))
    #expect(try await store.recent().map(\.content) == ["fresh survivor"])
}

@Test func storeDirectoriesHavePrivatePermissions() async throws {
    let (_, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let folderAttrs = try FileManager.default.attributesOfItem(atPath: folder.path)
    let blobsAttrs = try FileManager.default.attributesOfItem(
        atPath: folder.appendingPathComponent("Blobs").path
    )
    let folderPermissions = try #require(folderAttrs[.posixPermissions] as? Int)
    let blobsPermissions = try #require(blobsAttrs[.posixPermissions] as? Int)
    #expect((folderPermissions & 0o777) == 0o700)
    #expect((blobsPermissions & 0o777) == 0o700)
}

private func clipUpdateTriggerSQL(in folder: URL) throws -> String? {
    let dbQueue = try DatabaseQueue(path: folder.appendingPathComponent("pano.sqlite").path)
    return try dbQueue.read { db in
        try String.fetchOne(
            db,
            sql: "SELECT sql FROM sqlite_master WHERE type = 'trigger' AND name = 'clip_au'"
        )
    }
}

private func verifyFTSIntegrity(in folder: URL) throws {
    let dbQueue = try DatabaseQueue(path: folder.appendingPathComponent("pano.sqlite").path)
    try dbQueue.write { db in
        try db.execute(sql: "INSERT INTO clip_fts(clip_fts) VALUES ('integrity-check')")
    }
}

@Test func clipUpdateTriggerIsScopedOnFreshDatabase() throws {
    let (_, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let triggerSQL = try clipUpdateTriggerSQL(in: folder)
    #expect(triggerSQL?.contains("AFTER UPDATE OF content, ocr_text ON clip") == true)
    try verifyFTSIntegrity(in: folder)
}

@Test func clipUpdateTriggerIsScopedOnMigratedDatabase() async throws {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-tests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let dbPath = folder.appendingPathComponent("pano.sqlite").path

    do {
        let dbQueue = try DatabaseQueue(path: dbPath)
        try Migrations.migrator().migrate(dbQueue, upTo: "v1.1-indexes")
        let preMigrationSQL = try await dbQueue.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT sql FROM sqlite_master WHERE type = 'trigger' AND name = 'clip_au'"
            )
        }
        #expect(preMigrationSQL?.contains("AFTER UPDATE ON clip") == true)
        #expect(preMigrationSQL?.contains("AFTER UPDATE OF content, ocr_text ON clip") == false)
    }

    let store = try Store(folder: folder)
    let postMigrationSQL = try clipUpdateTriggerSQL(in: folder)
    #expect(postMigrationSQL?.contains("AFTER UPDATE OF content, ocr_text ON clip") == true)

    let id = try await store.insert(text("migrated searchable clip"))
    try await store.setPinned(true, id: id)
    #expect(try await store.search("migrated").map(\.id) == [id])
    try verifyFTSIntegrity(in: folder)
}

@Test func ftsStaysSynchronizedAcrossMetadataAndOCRUpdates() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let textId = try await store.insert(text("alpha beta gamma"))
    let dedupId = try await store.insert(text("alpha beta gamma"))
    #expect(dedupId == textId)
    try await store.setPinned(true, id: textId)
    try await store.setPinned(false, id: textId)
    #expect(try await store.search("beta").map(\.id) == [textId])
    try verifyFTSIntegrity(in: folder)

    let imageId = try await store.insert(
        ClipCapture(
            kind: .image,
            content: nil,
            representations: [.init(uti: "public.png", data: Data("fake-png".utf8))]
        )
    )
    try await store.setOCRText("initial invoice token", id: imageId)
    #expect(try await store.search("initial").map(\.id) == [imageId])
    try verifyFTSIntegrity(in: folder)

    // Second OCR write replaces ocr_text while COALESCE keeps the initial content.
    try await store.setOCRText("second receipt token", id: imageId)
    #expect(try await store.search("second").map(\.id) == [imageId])
    #expect(try await store.search("initial").map(\.id) == [imageId])
    try verifyFTSIntegrity(in: folder)

    // Third OCR write replaces ocr_text again; the previous OCR-only token must be removed from FTS.
    try await store.setOCRText("final summary token", id: imageId)
    #expect(try await store.search("final").map(\.id) == [imageId])
    #expect(try await store.search("second").isEmpty)
    #expect(try await store.search("initial").map(\.id) == [imageId])
    try verifyFTSIntegrity(in: folder)
}

@Test func maskedClipsAreExcludedFromFullTextSearch() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    var secret = text("sk-testmarker1234567890")
    secret.sensitivity = .secret
    secret.isMasked = true
    let secretId = try await store.insert(secret)
    try await store.insert(text("ordinary note"))

    // Prefix search for the masked secret returns zero rows, while normal clips remain searchable.
    #expect(try await store.search("sk").isEmpty)
    #expect(try await store.search("testmarker").isEmpty)
    #expect(try await store.search("ordinary").count == 1)

    // Re-copying (UPDATE trigger path) still keeps the masked clip out of FTS.
    _ = try await store.insert(secret)
    #expect(try await store.search("sk").isEmpty)

    // Paste-back payload remains intact until expiry.
    let payload = try await store.payload(of: secretId)
    #expect(payload.first?.data == Data("sk-testmarker1234567890".utf8))
}

@Test func maskedClipsCannotBePinnedOrAddedToPinboards() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let twoHoursAgo = Date(timeIntervalSinceNow: -2 * 60 * 60)
    var secret = text("sk-neverpin1234567890")
    secret.sensitivity = .secret
    secret.isMasked = true
    let secretId = try await store.insert(secret, now: twoHoursAgo)
    let boardId = try await store.createPinboard(name: "Keep", colour: "#2A6DF0", icon: nil)

    try await store.setPinned(true, id: secretId)
    try await store.addToPinboard(clipId: secretId, pinboardId: boardId)

    let recent = try await store.recent()
    #expect(recent.first?.isPinned == false)
    #expect(try await store.pinboardIds(of: secretId).isEmpty)
    #expect(try await store.sweepExpired() == 1)
    #expect(try await store.count() == 0)
}

@Test func storageBytesIncludesDatabaseAndBlobSizes() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let baseline = await store.storageBytes()
    #expect(baseline > 0)

    let blobSize = ClipContent.inlineThreshold + 16_384
    let big = Data(repeating: 0xAB, count: blobSize)
    let id = try await store.insert(
        ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: big)])
    )
    let withBlob = await store.storageBytes()
    #expect(withBlob >= Int64(blobSize))

    try await store.delete(id: id)
    let afterDelete = await store.storageBytes()
    #expect(afterDelete < withBlob)
}

@Test func payloadRoundTripsBlobAndInlineRepresentations() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let inlineData = Data("caption".utf8)
    let blobData = Data((0..<(ClipContent.inlineThreshold + 256)).map { UInt8($0 & 0xFF) })
    let id = try await store.insert(
        ClipCapture(
            kind: .image,
            content: "caption",
            representations: [
                .init(uti: "public.utf8-plain-text", data: inlineData),
                .init(uti: "public.png", data: blobData),
            ]
        )
    )

    let payload = try await store.payload(of: id)
    #expect(payload.count == 2)
    #expect(payload[0].uti == "public.utf8-plain-text")
    #expect(payload[0].data == inlineData)
    #expect(payload[1].uti == "public.png")
    #expect(payload[1].data == blobData)
}

@Test func concurrentDuplicateBlobInsertsLeaveSingleBlobFile() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let big = Data(repeating: 0x5A, count: ClipContent.inlineThreshold + 8_192)
    let capture = ClipCapture(
        kind: .image,
        content: nil,
        representations: [.init(uti: "public.png", data: big)]
    )

    let ids = try await withThrowingTaskGroup(of: Int64.self) { group in
        for _ in 0..<8 {
            group.addTask {
                try await store.insert(capture)
            }
        }
        var results: [Int64] = []
        for try await id in group {
            results.append(id)
        }
        return results
    }

    #expect(Set(ids).count == 1)
    let clipId = try #require(ids.first)
    #expect(try await store.count() == 1)
    #expect(try await store.recent().first?.copyCount == 8)

    let contents = try await store.contents(of: clipId)
    let blobPath = try #require(contents.first?.blobPath)
    let blobsDir = folder.appendingPathComponent("Blobs", isDirectory: true)
    let files = try FileManager.default.contentsOfDirectory(atPath: blobsDir.path)
    #expect(files == [blobPath])
}

@Test func concurrentReadsStayFastDuringBlobIO() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let past = now.addingTimeInterval(-40 * 24 * 60 * 60)

    var textCaptures: [ClipCapture] = []
    textCaptures.reserveCapacity(50)
    for i in 0..<50 {
        textCaptures.append(text("concurrent lookup target \(i)", bundle: "com.apple.Safari"))
    }
    try await store.insertAll(textCaptures, now: now)

    var expiredBlobs: [ClipCapture] = []
    expiredBlobs.reserveCapacity(12)
    for i in 0..<12 {
        var bytes = Data(repeating: UInt8(i + 1), count: 2 * 1024 * 1024)
        bytes[0] = UInt8(i)
        expiredBlobs.append(
            ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: bytes)])
        )
    }
    try await store.insertAll(expiredBlobs, now: past)

    let liveBlob = Data(repeating: 0xCC, count: 4 * 1024 * 1024)
    let liveBlobId = try await store.insert(
        ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: liveBlob)]),
        now: now
    )

    _ = try await store.recent()
    _ = try await store.search("target")

    let writerTask = Task {
        for i in 0..<4 {
            var bytes = Data(repeating: UInt8(0x80 + i), count: 4 * 1024 * 1024)
            bytes[0] = UInt8(i)
            try await store.insert(
                ClipCapture(kind: .image, content: nil, representations: [.init(uti: "public.png", data: bytes)]),
                now: now
            )
        }
    }
    let payloadTask = Task {
        for _ in 0..<4 {
            let loaded = try await store.payload(of: liveBlobId)
            #expect(loaded.first?.data.count == liveBlob.count)
        }
    }
    let sweepTask = Task {
        try await store.sweepExpired(now: now)
    }

    var recentTimings: [Double] = []
    var searchTimings: [Double] = []
    for _ in 0..<7 {
        let t0 = DispatchTime.now()
        let recentRows = try await store.recent()
        recentTimings.append(Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1_000_000)
        #expect(!recentRows.isEmpty)

        let t1 = DispatchTime.now()
        let searchRows = try await store.search("target")
        searchTimings.append(Double(DispatchTime.now().uptimeNanoseconds - t1.uptimeNanoseconds) / 1_000_000)
        #expect(searchRows.count == 50)
    }

    try await writerTask.value
    try await payloadTask.value
    let swept = try await sweepTask.value
    #expect(swept == 12)

    let recentMedian = recentTimings.sorted()[recentTimings.count / 2]
    let searchMedian = searchTimings.sorted()[searchTimings.count / 2]
    #expect(recentMedian < 10.0)
    #expect(searchMedian < 10.0)
}

@Test func listItemExposesExpiresAtForSecretsAndNormalClips() async throws {
    let (store, folder) = try tempStore()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date(timeIntervalSince1970: 1_700_000_000)
    var secret = text("sk-live-secret-token-123456")
    secret.sensitivity = .secret
    secret.isMasked = true
    try await store.insert(secret, now: now)
    try await store.insert(text("plain note"), now: now.addingTimeInterval(10))

    let recent = try await store.recent()
    let secretRow = try #require(recent.first { $0.isMasked })
    let normalRow = try #require(recent.first { !$0.isMasked })
    let secretExpiry = try #require(secretRow.expiresAt)
    let normalExpiry = try #require(normalRow.expiresAt)

    #expect(abs(secretExpiry.timeIntervalSince(now) - RetentionRules().secret) < 1)
    #expect(abs(normalExpiry.timeIntervalSince(now.addingTimeInterval(10)) - RetentionRules().other) < 1)

    let searchHit = try #require(try await store.search("plain").first)
    let searchExpiry = try #require(searchHit.expiresAt)
    #expect(abs(searchExpiry.timeIntervalSince(normalExpiry)) < 1)
}
