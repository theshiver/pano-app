import AppKit
import Foundation
import Testing

@testable import PanoStore
@testable import PanoUI

@MainActor
private func makeModel() throws -> (PanelModel, Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-ui-\(UUID().uuidString)", isDirectory: true)
    let store = try Store(folder: folder)
    let actions = PanelActions(paste: { _, _ in }, pasteText: { _, _ in }, close: {})
    return (PanelModel(store: store, actions: actions), store, folder)
}

private func text(_ s: String, appId: String? = nil, appName: String? = nil) -> ClipCapture {
    ClipCapture(
        kind: .text,
        content: s,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(s.utf8))],
        sourceBundleId: appId,
        sourceName: appName
    )
}

@MainActor
@Test func activateSelectsNewestFirst() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    try await store.insert(text("oldest"), now: now)
    try await store.insert(text("newest"), now: now.addingTimeInterval(10))

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.first?.content == "newest")
    #expect(model.selectedId == model.items.first?.id)
}

@MainActor
@Test func arrowSelectionMovesByID() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    try await store.insert(text("a"), now: now)
    try await store.insert(text("b"), now: now.addingTimeInterval(10))
    try await store.insert(text("c"), now: now.addingTimeInterval(20))

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.map(\.content) == ["c", "b", "a"])
    #expect(model.selectedId == model.items[0].id)

    model.moveSelection(by: 1)
    #expect(model.selectedId == model.items[1].id)
    model.moveSelection(by: 1)
    #expect(model.selectedId == model.items[2].id)
    model.moveSelection(by: 5)  // clamps
    #expect(model.selectedId == model.items[2].id)
    model.moveSelection(by: -10)  // clamps to top
    #expect(model.selectedId == model.items[0].id)
}

@MainActor
@Test func searchFiltersAndKeepsSelectionValid() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("apple pie"))
    try await store.insert(text("banana bread"))

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    model.query = "banana"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.count == 1)
    #expect(model.items.first?.content == "banana bread")
    #expect(model.selectedId == model.items.first?.id)
}

@MainActor
@Test func deleteMovesSelectionToNext() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    try await store.insert(text("a"), now: now)
    try await store.insert(text("b"), now: now.addingTimeInterval(10))
    try await store.insert(text("c"), now: now.addingTimeInterval(20))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    // items: c, b, a — selection on c
    model.deleteSelected()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.map(\.content) == ["b", "a"])
    #expect(model.selectedId == model.items.first?.id)  // moved to b
}

@MainActor
@Test func pinReordersToTop() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let aId = try await store.insert(text("a"), now: now)
    try await store.insert(text("b"), now: now.addingTimeInterval(10))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    // items: b, a — select a, pin it
    model.select(aId)
    model.togglePinSelected()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.first?.content == "a")
    #expect(model.items.first?.isPinned == true)
}

@MainActor
@Test func wholeQueryTransformNameSelectsTransform() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(
        ClipCapture(
            kind: .text, content: "#2A6DF0",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("#2A6DF0".utf8))]
        )
    )
    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    model.query = "colour"
    try await Task.sleep(for: .milliseconds(50))
    // Not filtered away, and the colour transform is auto-selected.
    #expect(model.items.count == 1)
    #expect(model.activeTransformId == "colour")
}

@Test func searchCompletionSuggestsKeysAndValues() {
    let apps = ["Xcode", "Google Chrome"]
    #expect(PanelModel.completion(for: "t", apps: apps) == "ype:")
    #expect(PanelModel.completion(for: "invoice a", apps: apps) == "pp:")
    #expect(PanelModel.completion(for: "type:i", apps: apps) == "mage")
    #expect(PanelModel.completion(for: "app:x", apps: apps) == "code")
    #expect(PanelModel.completion(for: "app:g", apps: apps) == "oogle")
    #expect(PanelModel.completion(for: "type:image", apps: apps) == nil)
    #expect(PanelModel.completion(for: "hello ", apps: apps) == nil)
    #expect(PanelModel.completion(for: "", apps: apps) == nil)
}

@MainActor
@Test func richPreviewStripsHtmlBackgroundAndNormalizesExtremeFontSizes() {
    let html = "<p style='background-color:#ff0;color:#000;font-size:48px'>Big</p><p style='font-size:8px'>Tiny</p>"
    let attr = RichPreview.attributed(html: html)
    #expect(attr != nil)
    if let attr {
        let ns = NSAttributedString(attr)
        let full = NSRange(location: 0, length: ns.length)
        var foundBackground = false
        var minSize = CGFloat.greatestFiniteMagnitude
        var maxSize: CGFloat = 0
        ns.enumerateAttributes(in: full) { attrs, _, _ in
            if attrs[.backgroundColor] != nil { foundBackground = true }
            if let font = attrs[.font] as? NSFont {
                minSize = min(minSize, font.pointSize)
                maxSize = max(maxSize, font.pointSize)
            }
        }
        #expect(!foundBackground)
        #expect(minSize >= 12.0)
        #expect(maxSize <= 17.6)
    }
}

@MainActor
@Test func hotKeyRecorderFormatsSpecialKeysCleanly() {
    #expect(
        HotKeyRecorderField.RecorderView.displayString(
            keyCode: 49, modifiers: [.command, .shift], charactersIgnoringModifiers: " "
        ) == "⇧⌘Space"
    )
    #expect(
        HotKeyRecorderField.RecorderView.displayString(
            keyCode: 36, modifiers: [.command], charactersIgnoringModifiers: "\r"
        ) == "⌘↩"
    )
}

@MainActor
@Test func activateWithActiveFiltersRunsSingleReload() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    try await store.insert(text("oldest", appId: "com.apple.Safari", appName: "Safari"), now: now)
    try await store.insert(
        text("newest", appId: "com.apple.Safari", appName: "Safari"),
        now: now.addingTimeInterval(10)
    )
    let boardId = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: nil)

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.query = "oldest"
    model.selectApp("com.apple.Safari")
    model.selectPinboard(boardId)
    try await Task.sleep(for: .milliseconds(50))

    var scopes: [ReloadScope] = []
    model.onReload = { scopes.append($0) }

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.all])
    #expect(model.query.isEmpty)
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == nil)
    #expect(model.items.first?.content == "newest")
    #expect(model.selectedId == model.items.first?.id)
}

@MainActor
@Test func togglePinReloadsItemsOnlyWithoutChromeQueries() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let aId = try await store.insert(text("a", appId: "com.apple.Safari", appName: "Safari"), now: now)
    try await store.insert(
        text("b", appId: "com.apple.Safari", appName: "Safari"),
        now: now.addingTimeInterval(10)
    )
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    let initialTotal = model.totalCount
    let initialApps = model.apps
    let initialBytes = model.storageBytes

    // Insert an out-of-band clip from a new app so any chrome query would change model chrome state.
    try await store.insert(
        text("extra", appId: "com.example.Extra", appName: "Extra"),
        now: now.addingTimeInterval(20)
    )

    var scopes: [ReloadScope] = []
    model.onReload = { scopes.append($0) }

    model.togglePin(aId)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.items])
    #expect(model.items.first?.id == aId)
    #expect(model.items.first?.isPinned == true)
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)
    #expect(model.storageBytes == initialBytes)
}

@MainActor
@Test func createAndDeletePinboardScopeReloads() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("alpha", appId: "com.apple.Safari", appName: "Safari"))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    let initialTotal = model.totalCount
    let initialApps = model.apps
    try await store.insert(text("extra", appId: "com.example.Extra", appName: "Extra"))

    var scopes: [ReloadScope] = []
    model.onReload = { scopes.append($0) }

    model.createPinboard(name: "Work", colour: "#2A6DF0", icon: "briefcase")
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.pinboards])
    #expect(model.pinboards.map(\.name) == ["Work"])
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)

    model.createPinboard(name: "Personal", colour: "#34C759", icon: nil)
    try await Task.sleep(for: .milliseconds(50))

    let workId = try #require(model.pinboards.first { $0.name == "Work" }?.id)
    let personalId = try #require(model.pinboards.first { $0.name == "Personal" }?.id)

    scopes.removeAll()
    model.deletePinboard(personalId)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.pinboards])
    #expect(model.pinboards.map(\.name) == ["Work"])
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)

    model.selectPinboard(workId)
    try await Task.sleep(for: .milliseconds(50))

    scopes.removeAll()
    model.deletePinboard(workId)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [[.pinboards, .items]])
    #expect(model.selectedPinboardId == nil)
    #expect(model.pinboards.isEmpty)
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)
}

@MainActor
@Test func pinboardMembershipEditsScopeReloads() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let alphaId = try await store.insert(text("alpha", appId: "com.apple.Safari", appName: "Safari"))
    let boardId = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: nil)
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    let initialTotal = model.totalCount
    let initialApps = model.apps
    try await store.insert(text("extra", appId: "com.example.Extra", appName: "Extra"))

    var scopes: [ReloadScope] = []
    model.onReload = { scopes.append($0) }

    // Adding or toggling membership while not viewing that pinboard skips reloading.
    model.addClip(alphaId, toPinboard: boardId)
    try await Task.sleep(for: .milliseconds(50))
    #expect(scopes.isEmpty)

    model.toggleSelectedClipInPinboard(rank: 1)
    try await Task.sleep(for: .milliseconds(50))
    #expect(scopes.isEmpty)

    // Viewing the target pinboard reloads only .items.
    model.selectPinboard(boardId)
    try await Task.sleep(for: .milliseconds(50))

    scopes.removeAll()
    model.addClip(alphaId, toPinboard: boardId)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.items])
    #expect(model.items.map(\.id) == [alphaId])
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)

    scopes.removeAll()
    model.toggleSelectedClipInPinboard(rank: 1)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.items])
    #expect(model.items.isEmpty)
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)
}

@MainActor
@Test func deleteItemScopesByPinboardVsHistory() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let alphaId = try await store.insert(text("alpha", appId: "com.apple.Safari", appName: "Safari"), now: now)
    let betaId = try await store.insert(
        text("beta", appId: "com.apple.Safari", appName: "Safari"),
        now: now.addingTimeInterval(10)
    )
    let boardId = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: nil)
    try await store.addToPinboard(clipId: alphaId, pinboardId: boardId)

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    let initialTotal = model.totalCount
    let initialApps = model.apps
    try await store.insert(
        text("extra", appId: "com.example.Extra", appName: "Extra"),
        now: now.addingTimeInterval(20)
    )

    model.selectPinboard(boardId)
    try await Task.sleep(for: .milliseconds(50))

    var scopes: [ReloadScope] = []
    model.onReload = { scopes.append($0) }

    // Removing from an active pinboard reloads only .items.
    model.deleteItem(alphaId)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [.items])
    #expect(model.items.isEmpty)
    #expect(model.totalCount == initialTotal)
    #expect(model.apps == initialApps)

    // Permanently deleting from history reloads [.items, .chrome].
    model.selectPinboard(nil)
    try await Task.sleep(for: .milliseconds(50))

    scopes.removeAll()
    model.deleteItem(betaId)
    try await Task.sleep(for: .milliseconds(50))

    #expect(scopes == [[.items, .chrome]])
    #expect(!model.items.contains { $0.id == betaId })
    #expect(model.totalCount == 2)
    #expect(model.apps.contains { $0.id == "com.example.Extra" })
}

@MainActor
@Test func selectiveReadsSkipUnrelatedBlobs() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let pngBlob = Data(repeating: 0x42, count: ClipContent.inlineThreshold + 1024)
    let tiffBlob = Data(repeating: 0x99, count: ClipContent.inlineThreshold + 4096)
    let rtfData = Data("{\\rtf1\\ansi hello}".utf8)
    let plainData = Data("hello".utf8)

    let id = try await store.insert(
        ClipCapture(
            kind: .image,
            content: "hello",
            representations: [
                .init(uti: "public.png", data: pngBlob),
                .init(uti: "public.tiff", data: tiffBlob),
                .init(uti: "public.rtf", data: rtfData),
                .init(uti: "public.utf8-plain-text", data: plainData),
            ]
        )
    )

    let contents = try await store.contents(of: id)
    let tiffBlobName = try #require(contents.first(where: { $0.uti == "public.tiff" })?.blobPath)
    try FileManager.default.removeItem(
        at: folder.appendingPathComponent("Blobs").appendingPathComponent(tiffBlobName)
    )

    #expect(await model.imageData(for: id) == pngBlob)
    let richPayload = await model.payload(for: id, utis: RichPreview.utis)
    #expect(richPayload.map(\.uti) == ["public.rtf"])
    #expect(richPayload.map(\.data) == [rtfData])
    // Through the store, not the ClipDrag static: parallel tests overwrite that closure.
    #expect(try await store.firstPayload(of: id, uti: "public.png")?.data == pngBlob)
    #expect(try await store.firstPayload(of: id, uti: "public.jpeg") == nil)
}

private func clip(
    _ text: String,
    kind: Clip.Kind = .text,
    bundleId: String? = nil,
    sourceName: String? = nil
) -> ClipCapture {
    ClipCapture(
        kind: kind,
        content: text,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(text.utf8))],
        sourceBundleId: bundleId,
        sourceName: sourceName
    )
}

@MainActor
@Test func appRailFiltersByExactBundleIdAndCombinesWithSearch() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let pinnedId = try await store.insert(
        clip("config pinned", bundleId: "com.apple.Safari", sourceName: "Safari"),
        now: now
    )
    try await store.setPinned(true, id: pinnedId)
    try await store.insert(
        clip("config recent", bundleId: "com.apple.Safari", sourceName: "Safari"),
        now: now.addingTimeInterval(10)
    )
    try await store.insert(
        clip("other safari", bundleId: "com.apple.Safari", sourceName: "Safari"),
        now: now.addingTimeInterval(20)
    )
    try await store.insert(
        clip(
            "config preview",
            bundleId: "com.apple.SafariTechnologyPreview",
            sourceName: "Safari Technology Preview"
        ),
        now: now.addingTimeInterval(30)
    )

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    // Selecting an app in the rail with an empty query must filter by exact bundle ID, not short-circuit.
    model.selectApp("com.apple.Safari")
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.map(\.content) == ["config pinned", "other safari", "config recent"])

    // Combining app rail selection with FTS terms keeps exact app scope and pinned order.
    model.query = "con"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.map(\.content) == ["config pinned", "config recent"])

    // Combining app rail selection with typed app: applies both predicates with AND.
    model.query = "app:Preview"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.isEmpty)

    // Deselecting the rail app restores typed app: substring matching across both apps.
    model.selectApp("com.apple.Safari")
    model.query = "app:Safari con"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.map(\.content) == ["config pinned", "config preview", "config recent"])
}

@MainActor
@Test func typeCodeQueryPreservesPinnedOrder() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let pinnedId = try await store.insert(clip("let pinned = 1", kind: .code), now: now)
    try await store.setPinned(true, id: pinnedId)
    try await store.insert(clip("let newer = 2", kind: .code), now: now.addingTimeInterval(10))
    try await store.insert(clip("plain note", kind: .text), now: now.addingTimeInterval(20))

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    model.query = "type:code"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.map(\.content) == ["let pinned = 1", "let newer = 2"])
}

@MainActor
@Test func maskedClipBlocksTransformsEvenWhenTypingTransformName() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let jwt =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
        + "eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IlRlc3QifQ."
        + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    try await store.insert(
        ClipCapture(
            kind: .text,
            content: jwt,
            representations: [.init(uti: "public.utf8-plain-text", data: Data(jwt.utf8))],
            sensitivity: .secret,
            isMasked: true
        )
    )

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.selectedItem?.isMasked == true)
    #expect(model.availableTransforms.isEmpty)
    #expect(model.transformOutput == nil)

    model.query = "jwt"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.availableTransforms.isEmpty)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)

    model.toggleTransform("jwt")
    #expect(model.transformOutput == nil)
}

@MainActor
@Test func maskedClipBlocksPinAndPinboardActions() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let secretId = try await store.insert(
        ClipCapture(
            kind: .text,
            content: "sk-testmarker1234567890",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("sk-testmarker1234567890".utf8))],
            sensitivity: .secret,
            isMasked: true
        )
    )
    let boardId = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: nil)

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.togglePin(secretId)
    model.addClip(secretId, toPinboard: boardId)
    model.toggleSelectedClipInPinboard(rank: 1)
    try await Task.sleep(for: .milliseconds(50))

    #expect(model.items.first?.isPinned == false)
    #expect(try await store.pinboardIds(of: secretId).isEmpty)
}
