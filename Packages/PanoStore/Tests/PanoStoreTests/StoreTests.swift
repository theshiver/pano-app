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
