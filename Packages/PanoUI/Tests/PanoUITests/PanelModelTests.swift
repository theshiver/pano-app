import AppKit
import Foundation
import Testing
import os

@testable import PanoStore
@testable import PanoUI

@MainActor
private func makeModel(
    actions: PanelActions = PanelActions(paste: { _, _ in }, pasteText: { _, _ in }, close: {})
) throws -> (PanelModel, Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-ui-\(UUID().uuidString)", isDirectory: true)
    let store = try Store(folder: folder)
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
@Test func controlNAndControlPMoveSelection() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    try await store.insert(text("a"), now: now)
    try await store.insert(text("b"), now: now.addingTimeInterval(10))
    try await store.insert(text("c"), now: now.addingTimeInterval(20))

    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.selectedId == model.items[0].id)

    #expect(model.handleKeyDown(keyCode: 45, charactersIgnoringModifiers: "n", modifiers: .control))
    #expect(model.selectedId == model.items[1].id)

    #expect(model.handleKeyDown(keyCode: 45, charactersIgnoringModifiers: "n", modifiers: .control))
    #expect(model.selectedId == model.items[2].id)

    #expect(model.handleKeyDown(keyCode: 35, charactersIgnoringModifiers: "p", modifiers: .control))
    #expect(model.selectedId == model.items[1].id)

    // Text selection shortcuts stay unconsumed.
    #expect(!model.handleKeyDown(keyCode: 8, charactersIgnoringModifiers: "c", modifiers: .command))
    #expect(!model.handleKeyDown(keyCode: 0, charactersIgnoringModifiers: "a", modifiers: .command))
}

@MainActor
@Test func escapeClearsQueryBeforeClosing() async throws {
    let closedCount = OSAllocatedUnfairLock(initialState: 0)
    let actions = PanelActions(
        paste: { _, _ in },
        pasteText: { _, _ in },
        close: { closedCount.withLock { $0 += 1 } }
    )
    let (model, store, folder) = try makeModel(actions: actions)
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("hello world"))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.query = "hello"
    #expect(model.handleKeyDown(keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifiers: []))
    #expect(model.query.isEmpty)
    #expect(closedCount.withLock { $0 } == 0)

    #expect(model.handleKeyDown(keyCode: 53, charactersIgnoringModifiers: "\u{1B}", modifiers: []))
    #expect(closedCount.withLock { $0 } == 1)
}

@MainActor
@Test func commandTCyclesTransformsForwardAndBackward() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let json = #"{"hello":"world"}"#
    try await store.insert(text(json))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    let ids = model.availableTransforms.map(\.id)
    #expect(!ids.isEmpty)
    #expect(model.activeTransformId == nil)

    // Forward cycle visits every transform then wraps back to nil.
    for expected in ids {
        #expect(model.handleKeyDown(keyCode: 17, charactersIgnoringModifiers: "t", modifiers: .command))
        #expect(model.activeTransformId == expected)
    }
    #expect(model.handleKeyDown(keyCode: 17, charactersIgnoringModifiers: "t", modifiers: .command))
    #expect(model.activeTransformId == nil)

    // Backward cycle (⌘⇧T) wraps to the last transform first.
    #expect(model.handleKeyDown(keyCode: 17, charactersIgnoringModifiers: "T", modifiers: [.command, .shift]))
    #expect(model.activeTransformId == ids.last)
}

@MainActor
@Test func optionDigitPastesColourFormat() async throws {
    let pasted = OSAllocatedUnfairLock(initialState: [String]())
    let actions = PanelActions(
        paste: { _, _ in },
        pasteText: { text, _ in pasted.withLock { $0.append(text) } },
        close: {}
    )
    let (model, store, folder) = try makeModel(actions: actions)
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(
        ClipCapture(
            kind: .colour, content: "#2A6DF0",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("#2A6DF0".utf8))]
        )
    )
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    // Not consumed while colour transform is inactive.
    #expect(!model.handleKeyDown(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: .option))
    #expect(pasted.withLock { $0 }.isEmpty)

    // Activate colour transform via ⌘T, then paste HEX (⌥1) and RGB (⌥2).
    #expect(model.handleKeyDown(keyCode: 17, charactersIgnoringModifiers: "t", modifiers: .command))
    #expect(model.activeTransformId == "colour")
    let formats = model.transformOutput?.formats ?? []
    #expect(formats.count == 5)

    #expect(model.handleKeyDown(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: .option))
    #expect(model.handleKeyDown(keyCode: 19, charactersIgnoringModifiers: "2", modifiers: .option))
    #expect(pasted.withLock { $0 } == [formats[0].value, formats[1].value])
}

@MainActor
@Test func commandOValidatesURLSchemesAndDispatchesOpenURL() async throws {
    let opened = OSAllocatedUnfairLock(initialState: [URL]())
    let actions = PanelActions(
        paste: { _, _ in },
        pasteText: { _, _ in },
        close: {},
        openURL: { url in opened.withLock { $0.append(url) } }
    )
    let (model, store, folder) = try makeModel(actions: actions)
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let validId = try await store.insert(
        ClipCapture(
            kind: .url, content: "https://example.com/docs",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("https://example.com/docs".utf8))]
        ),
        now: now
    )
    let mailtoId = try await store.insert(
        ClipCapture(
            kind: .url, content: "mailto:hello@example.com",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("mailto:hello@example.com".utf8))]
        ),
        now: now.addingTimeInterval(10)
    )
    let fileId = try await store.insert(
        ClipCapture(
            kind: .url, content: "file:///etc/passwd",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("file:///etc/passwd".utf8))]
        ),
        now: now.addingTimeInterval(20)
    )
    let jsId = try await store.insert(
        ClipCapture(
            kind: .url, content: "javascript:alert(1)",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("javascript:alert(1)".utf8))]
        ),
        now: now.addingTimeInterval(30)
    )

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.select(jsId)
    #expect(model.selectedURL == nil)
    #expect(!model.handleKeyDown(keyCode: 31, charactersIgnoringModifiers: "o", modifiers: .command))

    model.select(fileId)
    #expect(model.selectedURL == nil)
    #expect(!model.handleKeyDown(keyCode: 31, charactersIgnoringModifiers: "o", modifiers: .command))

    model.select(mailtoId)
    #expect(model.selectedURL?.absoluteString == "mailto:hello@example.com")
    #expect(model.handleKeyDown(keyCode: 31, charactersIgnoringModifiers: "o", modifiers: .command))

    model.select(validId)
    #expect(model.selectedURL?.absoluteString == "https://example.com/docs")
    #expect(model.handleKeyDown(keyCode: 31, charactersIgnoringModifiers: "o", modifiers: .command))

    #expect(opened.withLock { $0.map(\.absoluteString) } == ["mailto:hello@example.com", "https://example.com/docs"])
}

@MainActor
@Test func commandFRequestsSearchFocus() async throws {
    let (model, _, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let before = model.focusRequests
    #expect(model.handleKeyDown(keyCode: 3, charactersIgnoringModifiers: "f", modifiers: .command))
    #expect(model.focusRequests == before + 1)
}
