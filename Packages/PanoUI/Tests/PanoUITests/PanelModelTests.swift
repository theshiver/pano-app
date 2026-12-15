import AppKit
import Foundation
import Testing
import os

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
@Test func excludeAppPersistsRuleNotifiesCallbackAndClearsUnpinned() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let notified = OSAllocatedUnfairLock(initialState: 0)
    model.onExclusionsChanged = {
        notified.withLock { $0 += 1 }
    }

    let figmaUnpinned = ClipCapture(
        kind: .text, content: "figma layer",
        representations: [.init(uti: "public.utf8-plain-text", data: Data("figma layer".utf8))],
        sourceBundleId: "com.figma.Desktop", sourceName: "Figma"
    )
    let figmaPinned = ClipCapture(
        kind: .text, content: "figma pinned",
        representations: [.init(uti: "public.utf8-plain-text", data: Data("figma pinned".utf8))],
        sourceBundleId: "com.figma.Desktop", sourceName: "Figma"
    )
    let safariClip = ClipCapture(
        kind: .text, content: "safari note",
        representations: [.init(uti: "public.utf8-plain-text", data: Data("safari note".utf8))],
        sourceBundleId: "com.apple.Safari", sourceName: "Safari"
    )

    try await store.insert(figmaUnpinned)
    let pinnedId = try await store.insert(figmaPinned)
    try await store.setPinned(true, id: pinnedId)
    try await store.insert(safariClip)

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.items.count == 3)
    #expect(model.apps.map(\.bundleId).contains("com.figma.Desktop"))

    // First exclude only images from Figma without clearing clips.
    model.excludeApp(bundleId: "com.figma.Desktop", displayName: "Figma", kinds: [.image], clearUnpinned: false)
    try await Task.sleep(for: .milliseconds(80))
    #expect(try await store.exclusionRules()["com.figma.Desktop"] == .some([.image]))
    #expect(notified.withLock { $0 } == 1)
    #expect(model.items.count == 3)

    // Excluding a second kind merges with the existing partial rule.
    model.excludeApp(bundleId: "com.figma.Desktop", displayName: "Figma", kinds: [.file], clearUnpinned: false)
    try await Task.sleep(for: .milliseconds(80))
    #expect(try await store.exclusionRules()["com.figma.Desktop"] == .some([.image, .file]))
    #expect(notified.withLock { $0 } == 2)

    // Full exclusion with clearUnpinned removes unpinned Figma clips, keeps pinned and Safari clips.
    model.excludeApp(bundleId: "com.figma.Desktop", displayName: "Figma", kinds: nil, clearUnpinned: true)
    try await Task.sleep(for: .milliseconds(80))
    #expect(try await store.exclusionRules()["com.figma.Desktop"] == .some(nil))
    #expect(notified.withLock { $0 } == 3)
    #expect(Set(model.items.compactMap(\.content)) == ["figma pinned", "safari note"])
}

@Test func toggledKindsNormalizesAllAndEmptyToNil() {
    // From all types (nil), toggling one kind narrows to that kind.
    #expect(ExclusionFormatting.toggledKinds(current: nil, toggling: .image) == [.image])
    // Toggling the only kind off returns to nil (all types).
    #expect(ExclusionFormatting.toggledKinds(current: [.image], toggling: .image) == nil)
    // Toggling an additional kind adds it.
    #expect(ExclusionFormatting.toggledKinds(current: [.image], toggling: .file) == [.image, .file])
    // Selecting every kind normalizes to nil (all types).
    let almostAll = Set(Clip.Kind.allCases.filter { $0 != .file })
    #expect(ExclusionFormatting.toggledKinds(current: almostAll, toggling: .file) == nil)
}
