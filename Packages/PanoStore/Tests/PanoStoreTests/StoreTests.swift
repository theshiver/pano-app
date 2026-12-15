import Foundation
import Testing

@testable import PanoStore

private func tempStore() throws -> (Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-tests-\(UUID().uuidString)", isDirectory: true)
    return (try Store(folder: folder), folder)
}

private func text(_ s: String, bundle: String? = nil) -> ClipCapture {
    ClipCapture(
        kind: .text,
        content: s,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(s.utf8))],
        sourceBundleId: bundle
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
    try await store.insert(text("a", bundle: "com.apple.Safari"), now: t0)
    try await store.insert(text("b", bundle: "com.apple.Safari"), now: t0.addingTimeInterval(1))
    try await store.insert(text("c", bundle: "com.apple.finder"), now: t0.addingTimeInterval(2))
    try await store.insert(text("no source"), now: t0.addingTimeInterval(3))
    let apps = try await store.sourceApps()
    #expect(apps.map(\.bundleId) == ["com.apple.finder", "com.apple.Safari"])
    #expect(apps.map(\.clipCount) == [1, 2])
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

    try await store.insert(codeArrow)
    try await store.insert(codePlain)
    try await store.insert(textArrow)
    try await store.insert(tripleEquals)
    try await store.insert(wildcards)
    try await store.insert(decoy)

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
