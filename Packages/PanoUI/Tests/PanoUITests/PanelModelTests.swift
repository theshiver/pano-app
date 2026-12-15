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

private func text(_ s: String) -> ClipCapture {
    ClipCapture(kind: .text, content: s, representations: [.init(uti: "public.utf8-plain-text", data: Data(s.utf8))])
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
@Test func moveRailSelectionCyclesAllAppsAndPinboards() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    try await store.insert(
        ClipCapture(
            kind: .text, content: "safari clip",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("safari clip".utf8))],
            sourceBundleId: "com.apple.Safari", sourceName: "Safari"
        ),
        now: now
    )
    try await store.insert(
        ClipCapture(
            kind: .text, content: "xcode clip",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("xcode clip".utf8))],
            sourceBundleId: "com.apple.dt.Xcode", sourceName: "Xcode"
        ),
        now: now.addingTimeInterval(10)
    )
    let board1 = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: "briefcase")
    let board2 = try await store.createPinboard(name: "Design", colour: "#E6563D", icon: "star")

    model.activate()
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == nil)

    model.moveRailSelection(by: 1)
    #expect(model.selectedAppId == "com.apple.dt.Xcode")
    #expect(model.selectedPinboardId == nil)

    model.moveRailSelection(by: 1)
    #expect(model.selectedAppId == "com.apple.Safari")
    #expect(model.selectedPinboardId == nil)

    model.moveRailSelection(by: 1)
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == board1)

    model.moveRailSelection(by: 1)
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == board2)

    model.moveRailSelection(by: 1)  // clamps at end
    #expect(model.selectedPinboardId == board2)

    model.moveRailSelection(by: -1)
    #expect(model.selectedPinboardId == board1)
    #expect(model.selectedAppId == nil)

    model.moveRailSelection(by: -5)  // clamps back to All
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == nil)
}

@MainActor
@Test func selectPinboardByRankSelectsBoardAndClearsApp() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(
        ClipCapture(
            kind: .text, content: "clip",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("clip".utf8))],
            sourceBundleId: "com.apple.Safari", sourceName: "Safari"
        )
    )
    let board1 = try await store.createPinboard(name: "One", colour: "#2A6DF0", icon: "pin")
    let board2 = try await store.createPinboard(name: "Two", colour: "#16A34A", icon: "star")

    model.activate()
    try await Task.sleep(for: .milliseconds(80))

    model.selectApp("com.apple.Safari")
    #expect(model.selectedAppId == "com.apple.Safari")

    model.selectPinboard(rank: 2)
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == board2)

    model.selectPinboard(rank: 1)
    #expect(model.selectedPinboardId == board1)

    model.selectPinboard(rank: 9)  // out of range ignored
    #expect(model.selectedPinboardId == board1)
}

@MainActor
@Test func updateAndMovePinboardPersistAndRefresh() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let board1 = try await store.createPinboard(name: "Alpha", colour: "#2A6DF0", icon: "pin")
    let board2 = try await store.createPinboard(name: "Beta", colour: "#16A34A", icon: "star")

    model.activate()
    try await Task.sleep(for: .milliseconds(80))

    model.updatePinboard(id: board1, name: "Alpha Renamed", colour: "#E6563D", icon: "bolt")
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.pinboards.first(where: { $0.id == board1 })?.name == "Alpha Renamed")
    #expect(model.pinboards.first(where: { $0.id == board1 })?.colour == "#E6563D")
    #expect(model.pinboards.first(where: { $0.id == board1 })?.icon == "bolt")

    model.movePinboard(board2, by: -1)
    #expect(model.pinboards.map(\.id) == [board2, board1])
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.pinboards.map(\.id) == [board2, board1])
    #expect(try await store.pinboards().map(\.id) == [board2, board1])
}

@MainActor
@Test func toggleClipInPinboardRefreshesClipPinboardIds() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let clipId = try await store.insert(text("snippet"))
    let board1 = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: "briefcase")
    let board2 = try await store.createPinboard(name: "Ideas", colour: "#D97706", icon: "bolt")

    model.activate()
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.clipPinboardIds[clipId] == nil)

    model.toggleClip(clipId, inPinboard: board1)
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.clipPinboardIds[clipId] == [board1])

    model.toggleClip(clipId, inPinboard: board2)
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.clipPinboardIds[clipId] == [board1, board2])

    model.toggleClip(clipId, inPinboard: board1)
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.clipPinboardIds[clipId] == [board2])
}
