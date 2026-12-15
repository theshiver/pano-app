import AppKit
import Foundation
import PanoTransforms
import Testing
import os

@testable import PanoStore
@testable import PanoUI

@MainActor
private func makeModel(
    paste: @escaping @Sendable (Int64, Bool) -> Void = { _, _ in },
    pasteText: @escaping @Sendable (String, String?) -> Void = { _, _ in }
) throws -> (PanelModel, Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-ui-\(UUID().uuidString)", isDirectory: true)
    let store = try Store(folder: folder)
    let actions = PanelActions(paste: paste, pasteText: pasteText, close: {})
    let model = PanelModel(store: store, actions: actions)
    model.previewCache = PreviewCache()
    return (model, store, folder)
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
@Test func selectingLargeClipsDoesNotRunTransformsSynchronouslyOnMainActor() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let plain500KB = String(repeating: "Plain text line without markup.\n", count: 16_000)
    let json500KB =
        "[" + Array(repeating: #"{"key":"value","count":42}"#, count: 18_000).joined(separator: ",") + "]"
    let md500KB =
        "# Title\n\n- Item one\n- Item two\n\n"
        + String(repeating: "Some **bold** text and `code`.\n", count: 15_000)

    let now = Date()
    let plainId = try await store.insert(text(plain500KB), now: now)
    let jsonId = try await store.insert(text(json500KB), now: now.addingTimeInterval(10))
    let mdId = try await store.insert(
        ClipCapture(
            kind: .code, content: md500KB,
            representations: [.init(uti: "public.utf8-plain-text", data: Data(md500KB.utf8))]
        ),
        now: now.addingTimeInterval(20)
    )

    let stats = OSAllocatedUnfairLock(initialState: (applicableCalls: 0, ranOnMainThread: false))
    model.transformEvaluator = PanelModel.TransformEvaluator(
        applicable: { content in
            let onMain = Thread.isMainThread
            stats.withLock {
                $0.applicableCalls += 1
                if onMain { $0.ranOnMainThread = true }
            }
            return Transforms.applicable(to: content)
        },
        apply: { transform, content in
            if Thread.isMainThread {
                stats.withLock { $0.ranOnMainThread = true }
            }
            return try transform.apply(content)
        }
    )

    model.activate()
    await model.waitForReload()

    let clock = ContinuousClock()
    for clipId in [plainId, jsonId, mdId] {
        model.previewCache.invalidate(id: clipId)
        if let item = model.items.first(where: { $0.id == clipId }) {
            _ = model.previewCache.language(for: item)
        }
        let start = clock.now
        model.select(clipId)
        let elapsed = start.duration(to: clock.now)

        let elapsedMs =
            Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1e15
        #expect(elapsedMs < 2.0)

        await model.waitForTransforms()
    }

    let finalStats = stats.withLock { $0 }
    #expect(finalStats.applicableCalls >= 3)
    #expect(!finalStats.ranOnMainThread)
}

@MainActor
@Test func rapidMoveSelectionCancelsSupersededTransformTasks() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    for i in 0..<20 {
        let content = i == 0 ? #"{"final":true}"# : "clip number \(i)"
        try await store.insert(text(content), now: now.addingTimeInterval(Double(i)))
    }

    let completedCount = OSAllocatedUnfairLock(initialState: 0)
    model.transformEvaluator = PanelModel.TransformEvaluator(
        applicable: { content in
            Thread.sleep(forTimeInterval: 0.01)
            if !Task.isCancelled {
                completedCount.withLock { $0 += 1 }
            }
            return Transforms.applicable(to: content)
        },
        apply: { try $0.apply($1) }
    )

    model.activate()
    await model.waitForReload()

    let beforeRapid = completedCount.withLock { $0 }
    for _ in 0..<19 {
        model.moveSelection(by: 1)
    }
    await model.waitForTransforms()

    let finalId = model.items.last?.id
    #expect(model.selectedId == finalId)
    #expect(model.availableTransforms.map(\.id).contains("json"))
    #expect(model.transformOutput == nil)
    let afterRapid = completedCount.withLock { $0 }
    #expect(afterRapid - beforeRapid < 19)
}

@MainActor
@Test func markdownClipComputesOnceAndServesReselectionFromCache() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let markdown = "# Heading\n\nSome **bold** text.\n\n- item one\n- item two"
    let now = Date()
    let plainId = try await store.insert(text("plain clip"), now: now)
    let mdId = try await store.insert(
        ClipCapture(
            kind: .code, content: markdown,
            representations: [.init(uti: "public.utf8-plain-text", data: Data(markdown.utf8))]
        ),
        now: now.addingTimeInterval(10)
    )

    let counts = OSAllocatedUnfairLock(initialState: (applicable: 0, markdownApply: 0))
    model.transformEvaluator = PanelModel.TransformEvaluator(
        applicable: { content in
            counts.withLock { $0.applicable += 1 }
            return Transforms.applicable(to: content)
        },
        apply: { transform, content in
            if transform.id == "markdown" {
                counts.withLock { $0.markdownApply += 1 }
            }
            return try transform.apply(content)
        }
    )

    model.activate()
    await model.waitForReload()

    #expect(model.selectedId == mdId)
    #expect(model.activeTransformId == "markdown")
    #expect(model.transformOutput?.html != nil)
    let firstPass = counts.withLock { $0 }
    #expect(firstPass.markdownApply == 1)
    #expect(firstPass.applicable == 1)

    model.select(plainId)
    await model.waitForTransforms()
    let afterPlain = counts.withLock { $0 }

    // Reselecting the cached Markdown clip should perform zero transform recomputation.
    model.select(mdId)
    #expect(model.availableTransforms.map(\.id).contains("markdown"))
    #expect(model.transformOutput?.html != nil)
    await model.waitForTransforms()
    let afterReselect = counts.withLock { $0 }
    #expect(afterReselect.markdownApply == firstPass.markdownApply)
    #expect(afterReselect.applicable == afterPlain.applicable)
}

@MainActor
@Test func pasteSelectedImmediatelyAfterActivatingTransformComputesOnDemand() async throws {
    let pasted = OSAllocatedUnfairLock<(text: String, html: String?)?>(initialState: nil)
    let (model, store, folder) = try makeModel(pasteText: { text, html in
        pasted.withLock { $0 = (text, html) }
    })
    defer { try? FileManager.default.removeItem(at: folder) }

    let markdown = "# Hello\n\n**World**"
    let clipId = try await store.insert(
        ClipCapture(
            kind: .text, content: markdown,
            representations: [.init(uti: "public.utf8-plain-text", data: Data(markdown.utf8))]
        )
    )

    model.activate()
    await model.waitForReload()
    #expect(model.selectedId == clipId)

    // Slow down background apply so pasteSelected runs before background completion.
    model.transformEvaluator = PanelModel.TransformEvaluator(
        applicable: { Transforms.applicable(to: $0) },
        apply: { transform, content in
            if !Thread.isMainThread {
                Thread.sleep(forTimeInterval: 0.2)
            }
            return try transform.apply(content)
        }
    )

    model.toggleTransform("markdown")
    model.pasteSelected(plainText: false)

    let result = pasted.withLock { $0 }
    #expect(result?.text == "Hello\n\nWorld")
    #expect(result?.html == "<h1>Hello</h1><p><strong>World</strong></p>")
}

@MainActor
@Test func previewCacheInvalidatesAndClearsTransformEntries() {
    let cache = PreviewCache()
    let output = TransformOutput("formatted", html: "<p>formatted</p>")

    cache.setAvailableTransformIds(["json", "clean"], for: 1)
    cache.setTransformOutput(output, for: 1, transformId: "json")
    cache.setAvailableTransformIds(["markdown"], for: 2)
    cache.setTransformOutput(output, for: 2, transformId: "markdown")

    #expect(cache.availableTransformIds(for: 1) == ["json", "clean"])
    #expect(cache.transformOutput(for: 1, transformId: "json") == output)

    cache.invalidate(id: 1)
    #expect(cache.availableTransformIds(for: 1) == nil)
    #expect(cache.transformOutput(for: 1, transformId: "json") == nil)
    #expect(cache.availableTransformIds(for: 2) == ["markdown"])
    #expect(cache.transformOutput(for: 2, transformId: "markdown") == output)

    cache.clearAll()
    #expect(cache.availableTransformIds(for: 2) == nil)
    #expect(cache.transformOutput(for: 2, transformId: "markdown") == nil)
}
