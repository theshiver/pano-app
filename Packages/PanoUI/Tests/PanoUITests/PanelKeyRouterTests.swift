import AppKit
import Carbon.HIToolbox
import Foundation
import Testing

@testable import PanoStore
@testable import PanoUI

private final class ActionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var pastedItems: [(id: Int64, plainText: Bool)] = []
    private var pastedTextItems: [(text: String, html: String?)] = []
    private var closedCount = 0
    private var openedSettingsCount = 0

    func recordPaste(id: Int64, plainText: Bool) {
        lock.withLock { pastedItems.append((id, plainText)) }
    }

    func recordPasteText(text: String, html: String?) {
        lock.withLock { pastedTextItems.append((text, html)) }
    }

    func recordClose() {
        lock.withLock { closedCount += 1 }
    }

    func recordSettings() {
        lock.withLock { openedSettingsCount += 1 }
    }

    var pasted: [(id: Int64, plainText: Bool)] { lock.withLock { pastedItems } }
    var pastedTexts: [(text: String, html: String?)] { lock.withLock { pastedTextItems } }
    var closeCount: Int { lock.withLock { closedCount } }
    var settingsCount: Int { lock.withLock { openedSettingsCount } }
}

@MainActor
private func makeTestContext() throws -> (PanelModel, Store, ActionRecorder, URL, String) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-router-\(UUID().uuidString)", isDirectory: true)
    let store = try Store(folder: folder)
    let recorder = ActionRecorder()
    let actions = PanelActions(
        paste: { id, plain in recorder.recordPaste(id: id, plainText: plain) },
        pasteText: { text, html in recorder.recordPasteText(text: text, html: html) },
        close: { recorder.recordClose() },
        openSettings: { recorder.recordSettings() }
    )
    let suite = "pano-router-test-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite) ?? .standard
    let model = PanelModel(store: store, actions: actions)
    model.prefs = Preferences(defaults: defaults)
    return (model, store, recorder, folder, suite)
}

private func textClip(_ content: String, bundleId: String? = nil, appName: String? = nil) -> ClipCapture {
    ClipCapture(
        kind: .text,
        content: content,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(content.utf8))],
        sourceBundleId: bundleId,
        sourceName: appName
    )
}

@MainActor
@Test func railCyclingCoversAllAppsSourceAppsAndPinboards() async throws {
    let (model, store, _, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    let now = Date()
    try await store.insert(
        textClip("safari clip", bundleId: "com.apple.Safari", appName: "Safari"),
        now: now
    )
    try await store.insert(
        textClip("xcode clip", bundleId: "com.apple.dt.Xcode", appName: "Xcode"),
        now: now.addingTimeInterval(10)
    )
    let workId = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: "briefcase")
    let designId = try await store.createPinboard(name: "Design", colour: "#E6563D", icon: "star")

    model.activate()
    await model.waitForReload()

    let router = PanelKeyRouter()
    let rightBracket = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_RightBracket), modifiers: .command, charactersIgnoringModifiers: "]"
    )
    let leftBracket = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_LeftBracket), modifiers: .command, charactersIgnoringModifiers: "["
    )

    let expectedAppIds = model.apps.map(\.id)
    #expect(expectedAppIds.count == 2)
    #expect(model.railSelection == .all)

    #expect(router.handle(rightBracket, model: model))
    #expect(model.railSelection == .app(expectedAppIds[0]))

    #expect(router.handle(rightBracket, model: model))
    #expect(model.railSelection == .app(expectedAppIds[1]))

    #expect(router.handle(rightBracket, model: model))
    #expect(model.railSelection == .pinboard(workId))

    #expect(router.handle(rightBracket, model: model))
    #expect(model.railSelection == .pinboard(designId))

    #expect(router.handle(rightBracket, model: model))
    #expect(model.railSelection == .all)

    // Reverse cycling with Command-[
    #expect(router.handle(leftBracket, model: model))
    #expect(model.railSelection == .pinboard(designId))

    #expect(router.handle(leftBracket, model: model))
    #expect(model.railSelection == .pinboard(workId))
}

@MainActor
@Test func layeredEscapeUnwindsPopoverQueryFilterThenCloses() async throws {
    let (model, store, recorder, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    try await store.insert(textClip("hello world", bundleId: "com.apple.Safari", appName: "Safari"))
    model.activate()
    await model.waitForReload()

    let router = PanelKeyRouter()
    let escape = PanelKeyRouter.KeyInput(keyCode: UInt16(kVK_Escape))

    model.selectApp("com.apple.Safari")
    model.query = "hello"
    model.openNewPinboard()

    // 1. Escape closes the open popover first.
    #expect(router.handle(escape, model: model))
    #expect(!model.isNewPinboardPresented)
    #expect(model.query == "hello")
    #expect(model.selectedAppId == "com.apple.Safari")
    #expect(recorder.closeCount == 0)

    // 2. Escape clears the search query second.
    #expect(router.handle(escape, model: model))
    #expect(model.query.isEmpty)
    #expect(model.selectedAppId == "com.apple.Safari")
    #expect(recorder.closeCount == 0)

    // 3. Escape clears the active rail filter third.
    #expect(router.handle(escape, model: model))
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == nil)
    #expect(recorder.closeCount == 0)

    // 4. Escape closes the panel fourth.
    #expect(router.handle(escape, model: model))
    #expect(recorder.closeCount == 1)
}

@MainActor
@Test func colourFormatSelectionAndDirectCopyShortcuts() async throws {
    let (model, store, recorder, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    try await store.insert(textClip("#2A6DF0"))
    model.activate()
    await model.waitForReload()

    let router = PanelKeyRouter()
    let cmdT = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_T), modifiers: .command, charactersIgnoringModifiers: "t"
    )
    #expect(router.handle(cmdT, model: model))
    await model.waitForTransforms()
    #expect(model.activeTransformId == "colour")
    #expect(model.colourFormats.count == 5)
    #expect(model.selectedColourFormatIndex == 0)

    let optDown = PanelKeyRouter.KeyInput(keyCode: UInt16(kVK_DownArrow), modifiers: .option)
    let optUp = PanelKeyRouter.KeyInput(keyCode: UInt16(kVK_UpArrow), modifiers: .option)
    let returnKey = PanelKeyRouter.KeyInput(keyCode: UInt16(kVK_Return))

    #expect(router.handle(optDown, model: model))
    #expect(router.handle(optDown, model: model))
    #expect(model.selectedColourFormatIndex == 2)

    #expect(router.handle(optUp, model: model))
    #expect(model.selectedColourFormatIndex == 1)

    // Return copies the highlighted RGB row.
    #expect(router.handle(returnKey, model: model))
    #expect(recorder.pastedTexts.last?.text == model.colourFormats[1].value)

    // Option-5 copies the Tailwind row directly.
    let opt5 = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_5), modifiers: .option, charactersIgnoringModifiers: "5"
    )
    #expect(router.handle(opt5, model: model))
    #expect(model.selectedColourFormatIndex == 4)
    #expect(recorder.pastedTexts.last?.text == model.colourFormats[4].value)

    // Option-1 copies HEX directly.
    let opt1 = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_1), modifiers: .option, charactersIgnoringModifiers: "1"
    )
    #expect(router.handle(opt1, model: model))
    #expect(model.selectedColourFormatIndex == 0)
    #expect(recorder.pastedTexts.last?.text == "#2A6DF0")
}

@MainActor
@Test func pinboardCreationDeleteConfirmationAndPopoverBypass() async throws {
    let (model, store, _, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    let boardId = try await store.createPinboard(name: "Temp", colour: "#2A6DF0", icon: "pin")
    model.activate()
    await model.waitForReload()

    let router = PanelKeyRouter()
    let cmdN = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_N), modifiers: .command, charactersIgnoringModifiers: "n"
    )
    let cmdP = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_P), modifiers: .command, charactersIgnoringModifiers: "p"
    )
    let returnKey = PanelKeyRouter.KeyInput(keyCode: UInt16(kVK_Return))
    let escape = PanelKeyRouter.KeyInput(keyCode: UInt16(kVK_Escape))

    #expect(router.handle(cmdN, model: model))
    #expect(model.isNewPinboardPresented)

    // Shortcuts bypass while popover is open so form typing and Return work normally.
    #expect(!router.handle(cmdP, model: model))
    #expect(!router.handle(returnKey, model: model))

    // Escape closes the popover.
    #expect(router.handle(escape, model: model))
    #expect(!model.isNewPinboardPresented)

    // Select pinboard and press Command-Shift-Delete to request confirmation.
    model.selectPinboard(boardId)
    let cmdShiftDelete = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_Delete), modifiers: [.command, .shift]
    )
    #expect(router.handle(cmdShiftDelete, model: model))
    #expect(model.pendingDeletePinboard?.id == boardId)
    #expect(!router.handle(returnKey, model: model))

    model.confirmDeletePendingPinboard()
    try await Task.sleep(for: .milliseconds(60))
    #expect(model.selectedPinboardId == nil)
    #expect(model.pinboards.isEmpty)
}

@MainActor
@Test func transformHighlightOCRAndTextPreservationShortcuts() async throws {
    let (model, store, recorder, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    let now = Date()
    let codeId = try await store.insert(
        ClipCapture(
            kind: .code,
            content: "let answer = 42",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("let answer = 42".utf8))]
        ),
        now: now
    )
    let imageId = try await store.insert(
        ClipCapture(
            kind: .image,
            content: nil,
            representations: [.init(uti: "public.png", data: Data([0x89, 0x50, 0x4E, 0x47]))]
        ),
        now: now.addingTimeInterval(10)
    )
    let jsonId = try await store.insert(
        textClip("{\"hello\":\"world\"}"),
        now: now.addingTimeInterval(20)
    )

    model.activate()
    await model.waitForReload()

    let router = PanelKeyRouter()

    // Native Command-C is never intercepted so selectable preview text can copy.
    let cmdC = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_C), modifiers: .command, charactersIgnoringModifiers: "c"
    )
    #expect(!router.handle(cmdC, model: model))

    // Command-L returns focus to search.
    let beforeFocus = model.focusRequests
    let cmdL = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_L), modifiers: .command, charactersIgnoringModifiers: "l"
    )
    #expect(router.handle(cmdL, model: model))
    #expect(model.focusRequests == beforeFocus + 1)

    // Command-T cycles available transforms on the JSON clip and returns to nil.
    model.select(jsonId)
    await model.waitForTransforms()
    let cmdT = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_T), modifiers: .command, charactersIgnoringModifiers: "t"
    )
    let transformCount = model.availableTransforms.count
    #expect(transformCount > 0)
    for idx in 0..<transformCount {
        #expect(router.handle(cmdT, model: model))
        #expect(model.activeTransformId == model.availableTransforms[idx].id)
    }
    #expect(router.handle(cmdT, model: model))
    #expect(model.activeTransformId == nil)

    // Command-Shift-H toggles syntax highlighting on code clips only.
    model.select(codeId)
    await model.waitForTransforms()
    let cmdShiftH = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_H), modifiers: [.command, .shift], charactersIgnoringModifiers: "h"
    )
    let cmdShiftO = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_O), modifiers: [.command, .shift], charactersIgnoringModifiers: "o"
    )
    let initialHighlight = model.highlightCode
    #expect(router.handle(cmdShiftH, model: model))
    #expect(model.highlightCode == !initialHighlight)
    #expect(!router.handle(cmdShiftO, model: model))

    // Command-Shift-O toggles OCR on image clips only.
    model.select(imageId)
    let initialOCR = model.ocrEnabled
    #expect(router.handle(cmdShiftO, model: model))
    #expect(model.ocrEnabled == !initialOCR)
    #expect(!router.handle(cmdShiftH, model: model))

    // Command-, opens settings.
    let cmdComma = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_Comma), modifiers: .command, charactersIgnoringModifiers: ","
    )
    #expect(router.handle(cmdComma, model: model))
    #expect(recorder.settingsCount == 1)
}

@MainActor
@Test func commandRTogglesRevealForMaskedClipsOnly() async throws {
    let (model, store, _, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    let now = Date()
    let plainId = try await store.insert(textClip("hello"), now: now)
    let maskedId = try await store.insert(
        ClipCapture(
            kind: .text,
            content: "sk-live-secret-token",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("sk-live-secret-token".utf8))],
            isMasked: true,
            sensitivity: .secret
        ),
        now: now.addingTimeInterval(10)
    )

    model.activate()
    await model.waitForReload()

    let router = PanelKeyRouter()
    let cmdR = PanelKeyRouter.KeyInput(
        keyCode: UInt16(kVK_ANSI_R), modifiers: .command, charactersIgnoringModifiers: "r"
    )

    model.select(maskedId)
    await model.waitForTransforms()
    #expect(!model.isRevealed(maskedId))
    #expect(router.handle(cmdR, model: model))
    #expect(model.isRevealed(maskedId))
    #expect(router.handle(cmdR, model: model))
    #expect(!model.isRevealed(maskedId))

    model.select(plainId)
    await model.waitForTransforms()
    #expect(!router.handle(cmdR, model: model))
}

@MainActor
@Test func footerHintsLocalizeInEnglishAndTurkish() async throws {
    let (model, store, _, folder, suite) = try makeTestContext()
    defer {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    let english =
        Bundle.module.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    let turkish =
        Bundle.module.path(forResource: "tr", ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main

    try await store.insert(textClip("#2A6DF0"))
    model.activate()
    await model.waitForReload()

    model.toggleTransform("colour")
    await model.waitForTransforms()
    let enColour = PreviewPane.footerHint(for: model, bundle: english)
    let trColour = PreviewPane.footerHint(for: model, bundle: turkish)
    #expect(enColour.contains("⌥1–5"))
    #expect(trColour.contains("⌥1–5"))
    #expect(enColour != trColour)

    model.activeTransformId = nil
    model.query = "test"
    let enFiltered = PreviewPane.footerHint(for: model, bundle: english)
    let trFiltered = PreviewPane.footerHint(for: model, bundle: turkish)
    #expect(enFiltered.contains("Esc clear"))
    #expect(trFiltered.contains("Esc temizle"))
}
