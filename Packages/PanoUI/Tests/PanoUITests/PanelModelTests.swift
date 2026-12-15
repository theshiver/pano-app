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

private let sampleJWT =
    "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
    + "eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFkYSBMb3ZlbGFjZSIsImlhdCI6MTUxNjIzOTAyMn0."
    + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"

private func maskedJWT() -> ClipCapture {
    ClipCapture(
        kind: .text,
        content: sampleJWT,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(sampleJWT.utf8))],
        sensitivity: .secret,
        isMasked: true
    )
}

@MainActor
@Test func maskedJWTHidesTransformsAndPastesRawUntilRevealed() async throws {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-ui-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = try Store(folder: folder)
    let pastedIds = OSAllocatedUnfairLock(initialState: [Int64]())
    let pastedTexts = OSAllocatedUnfairLock(initialState: [String]())
    let actions = PanelActions(
        paste: { id, _ in pastedIds.withLock { $0.append(id) } },
        pasteText: { text, _ in pastedTexts.withLock { $0.append(text) } },
        close: {}
    )
    let model = PanelModel(store: store, actions: actions)

    let jwtId = try await store.insert(maskedJWT())
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    // While masked and hidden: no transforms exposed, no output, Return pastes raw stored token.
    #expect(model.selectedId == jwtId)
    #expect(model.revealedClipId == nil)
    #expect(model.availableTransforms.isEmpty)
    #expect(model.transformOutput == nil)

    // Typing "jwt" while masked must not activate transform or produce transformOutput.
    model.query = "jwt"
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.availableTransforms.isEmpty)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)

    model.pasteSelected()
    #expect(pastedIds.withLock { $0 } == [jwtId])
    #expect(pastedTexts.withLock { $0 }.isEmpty)

    // Revealing enables JWT transform, renders decoded JSON, and Return pastes decoded JSON.
    model.revealSelected()
    #expect(model.revealedClipId == jwtId)
    #expect(model.availableTransforms.contains(where: { $0.id == "jwt" }))

    model.toggleTransform("jwt")
    #expect(model.activeTransformId == "jwt")
    let output = try #require(model.transformOutput)
    #expect(output.text.contains("Ada Lovelace"))

    model.pasteSelected()
    #expect(pastedTexts.withLock { $0 } == [output.text])
}

@MainActor
@Test func revealResetsOnSelectionChangeHideDeactivateAndTimer() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let otherId = try await store.insert(text("plain item"), now: now)
    let jwtId = try await store.insert(maskedJWT(), now: now.addingTimeInterval(10))

    model.revealTimeout = .milliseconds(80)
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    // 1. Selection change clears reveal and active transform.
    model.revealSelected()
    model.toggleTransform("jwt")
    #expect(model.revealedClipId == jwtId)
    #expect(model.activeTransformId == "jwt")
    #expect(model.transformOutput != nil)

    model.select(otherId)
    #expect(model.revealedClipId == nil)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)

    // 2. Explicit hideRevealed clears reveal and active transform.
    model.select(jwtId)
    model.revealSelected()
    model.toggleTransform("jwt")
    model.hideRevealed()
    #expect(model.revealedClipId == nil)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)
    #expect(model.availableTransforms.isEmpty)

    // 3. Panel hide (deactivate) clears reveal and active transform.
    model.revealSelected()
    model.toggleTransform("jwt")
    model.deactivate()
    #expect(model.revealedClipId == nil)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)

    // 4. Inactivity timer automatically re-hides and clears transform state.
    model.revealSelected()
    model.toggleTransform("jwt")
    #expect(model.revealedClipId == jwtId)
    try await Task.sleep(for: .milliseconds(150))
    #expect(model.revealedClipId == nil)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)
    #expect(model.availableTransforms.isEmpty)
}

@MainActor
@Test func maskedClipDragBlocksPlaintextExport() async throws {
    let (_, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(maskedJWT())
    let item = try #require(try await store.recent().first)
    #expect(item.isMasked)
    #expect(ClipDrag(item).text.isEmpty)
}

@Test func maskedCopyLocalizesMetadataAndPreviewInEnglishAndTurkish() async throws {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-ui-copy-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = try Store(folder: folder)
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    var secret = maskedJWT()
    secret.sensitivity = .secret
    try await store.insert(secret, now: now)

    var card = text("4111 1111 1111 1111")
    card.sensitivity = .financial
    card.isMasked = true
    try await store.insert(card, now: now.addingTimeInterval(10))

    let items = try await store.recent()
    let secretItem = try #require(items.first { $0.sensitivity == .secret })
    let financialItem = try #require(items.first { $0.sensitivity == .financial })

    let checkTime = now.addingTimeInterval(8 * 60)  // 52m left on 1h secret

    let enPath = try #require(Bundle.module.path(forResource: "en", ofType: "lproj"))
    let trPath = try #require(Bundle.module.path(forResource: "tr", ofType: "lproj"))
    let enBundle = try #require(Bundle(path: enPath))
    let trBundle = try #require(Bundle(path: trPath))

    let enParts = MaskedCopy.rowMetadataParts(for: secretItem, now: checkTime, bundle: enBundle)
    #expect(enParts == ["hidden", "52m left"])
    #expect(!enParts.joined(separator: " · ").localizedCaseInsensitiveContains("not stored"))
    #expect(MaskedCopy.previewTitle(for: .secret, bundle: enBundle) == "Hidden secret")
    #expect(MaskedCopy.previewTitle(for: .financial, bundle: enBundle) == "Hidden financial data")
    #expect(
        MaskedCopy.previewBody(for: secretItem, now: checkTime, bundle: enBundle)
            .contains("Stored locally")
    )
    #expect(
        MaskedCopy.previewBody(for: financialItem, now: checkTime, bundle: enBundle)
            .contains("52m left")
    )

    let trParts = MaskedCopy.rowMetadataParts(for: secretItem, now: checkTime, bundle: trBundle)
    #expect(trParts == ["gizli", "52 dk kaldı"])
    #expect(MaskedCopy.previewTitle(for: .secret, bundle: trBundle) == "Gizlenen gizli bilgi")
    #expect(MaskedCopy.previewTitle(for: .financial, bundle: trBundle) == "Gizlenen finansal veri")
    #expect(
        MaskedCopy.previewBody(for: secretItem, now: checkTime, bundle: trBundle)
            .contains("yerel olarak saklanır")
    )

    let copyHint = MaskedCopy.footerHint(
        isRevealed: false, hasActiveTransform: false, inPinboard: false, autoPasteActive: false, bundle: enBundle
    )
    #expect(copyHint.contains("copy"))
    #expect(copyHint.contains("⌘R reveal"))

    let pasteRevealedHint = MaskedCopy.footerHint(
        isRevealed: true, hasActiveTransform: true, inPinboard: false, autoPasteActive: true, bundle: enBundle
    )
    #expect(pasteRevealedHint.contains("paste transformed"))
    #expect(pasteRevealedHint.contains("⌘R hide"))
}
