import AppKit
import Darwin
import Foundation
import PanoCore
import PanoTransforms
import Testing
import os

@testable import PanoStore
@testable import PanoUI

@MainActor
private func makeModel(
    paste: @escaping @Sendable (Int64, Bool) -> Void = { _, _ in },
    pasteText: @escaping @Sendable (String, String?) -> Void = { _, _ in },
    close: @escaping @Sendable () -> Void = {},
    openURL: @escaping @Sendable (URL) -> Void = { _ in }
) throws -> (PanelModel, Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-ui-\(UUID().uuidString)", isDirectory: true)
    let store = try Store(folder: folder)
    let actions = PanelActions(paste: paste, pasteText: pasteText, close: close, openURL: openURL)
    let model = PanelModel(store: store, actions: actions)
    model.previewCache = PreviewCache()
    return (model, store, folder)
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

@Test func richPreviewSanitizeHTMLStripsSubresourcesAndPreservesFormatting() {
    let html =
        "<head><link rel=\"stylesheet\" href=\"http://127.0.0.1/a.css\">"
        + "<style>@import url('http://127.0.0.1/b.css'); body{background:url('http://127.0.0.1/c.png')}</style></head>"
        + "<body>"
        + "<h1 onclick=\"alert(1)\">Heading</h1>"
        + "<p style=\"background:url('http://127.0.0.1/d.png')\" onmouseover=\"evil()\">"
        + "<strong>Bold</strong> and <em>italic</em> <code>x &lt; y</code></p>"
        + "<img src=\"http://127.0.0.1/marker\" alt=\"pixel\">"
        + "<iframe src=\"http://127.0.0.1/frame\">fallback</iframe>"
        + "<script>fetch('http://127.0.0.1/js')</script>"
        + "<svg><image href=\"http://127.0.0.1/svg.png\"/></svg>"
        + "<form action=\"http://127.0.0.1/post\"><input type=\"text\" value=\"secret\"></form>"
        + "<a href=\"https://example.com/a?x=1&amp;y=2\" onclick=\"evil()\">HTTPS</a>"
        + "<a href=\"mailto:test@example.com\">Mail</a>"
        + "<a href=\"javascript:alert(1)\">JS</a>"
        + "<a href=\"file:///etc/passwd\">File</a>"
        + "<table><thead><tr><th colspan=\"2\" style=\"color:red\">H</th></tr></thead>"
        + "<tbody><tr><td rowspan=\"2\">Cell</td></tr></tbody></table>"
        + "<ul><li>Item</li></ul><hr><br><sub>1</sub><sup>2</sup>"
        + "</body>"
    // Tidy may put insignificant whitespace before a closing tag; the version varies by macOS.
    let sanitized = RichPreview.sanitizeHTML(html)?.replacing(/\s+<\//, with: "</")
    #expect(sanitized != nil)
    if let sanitized {
        #expect(!sanitized.contains("<img"))
        #expect(!sanitized.contains("<link"))
        #expect(!sanitized.contains("<style"))
        #expect(!sanitized.contains("<iframe"))
        #expect(!sanitized.contains("<script"))
        #expect(!sanitized.contains("<svg"))
        #expect(!sanitized.contains("<form"))
        #expect(!sanitized.contains("<input"))
        #expect(!sanitized.contains("127.0.0.1"))
        #expect(!sanitized.contains("@import"))
        #expect(!sanitized.contains("url("))
        #expect(!sanitized.contains("onclick"))
        #expect(!sanitized.contains("onmouseover"))
        #expect(!sanitized.contains("style="))
        #expect(!sanitized.contains("javascript:"))
        #expect(!sanitized.contains("file://"))
        #expect(sanitized.contains("<h1>Heading</h1>"))
        #expect(sanitized.contains("<strong>Bold</strong>"))
        #expect(sanitized.contains("<em>italic</em>"))
        #expect(sanitized.contains("<code>x &lt; y</code>"))
        #expect(sanitized.contains("<a href=\"https://example.com/a?x=1&amp;y=2\">HTTPS</a>"))
        #expect(sanitized.contains("<a href=\"mailto:test@example.com\">Mail</a>"))
        #expect(sanitized.contains("<a>JS</a>"))
        #expect(sanitized.contains("<a>File</a>"))
        #expect(sanitized.contains("<th colspan=\"2\">H</th>"))
        #expect(sanitized.contains("<td rowspan=\"2\">Cell</td>"))
        #expect(sanitized.contains("<ul>"))
        #expect(sanitized.contains("<li>Item</li>"))
        #expect(sanitized.contains("</ul>"))
        #expect(sanitized.contains("<hr>"))
        #expect(sanitized.contains("<br>"))
        #expect(sanitized.contains("<sub>1</sub>"))
        #expect(sanitized.contains("<sup>2</sup>"))
    }
}

@MainActor
@Test func richPreviewSanitizeHTMLReturnsNilOnMalformedInput() {
    let malformed = "<p>hello\0world</p>"
    #expect(RichPreview.sanitizeHTML(malformed) == nil)
    #expect(RichPreview.attributed(html: malformed) == nil)
}

@MainActor
@Test func richPreviewAttributedHTMLMakesZeroLoopbackRequests() throws {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    try #require(fd >= 0)
    defer { Darwin.close(fd) }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: in_addr_t(INADDR_LOOPBACK).bigEndian)

    let bindResult = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
            Darwin.bind(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    try #require(bindResult == 0)
    try #require(Darwin.listen(fd, 8) == 0)

    var boundAddr = sockaddr_in()
    var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
            Darwin.getsockname(fd, sockaddrPtr, &addrLen)
        }
    }
    try #require(nameResult == 0)
    let port = UInt16(bigEndian: boundAddr.sin_port)
    try #require(port > 0)

    let html =
        "<p>Hello</p>"
        + "<img src=\"http://127.0.0.1:\(port)/marker\">"
        + "<link rel=\"stylesheet\" href=\"http://127.0.0.1:\(port)/style.css\">"
        + "<style>@import url('http://127.0.0.1:\(port)/import.css');"
        + "body{background:url('http://127.0.0.1:\(port)/bg.png')}</style>"
        + "<iframe src=\"http://127.0.0.1:\(port)/frame\"></iframe>"
        + "<div style=\"background-image:url('http://127.0.0.1:\(port)/inline.png')\">World</div>"

    let attr = RichPreview.attributed(html: html)
    #expect(attr != nil)
    if let attr {
        let plain = String(attr.characters)
        #expect(plain.contains("Hello"))
        #expect(plain.contains("World"))
    }

    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    let ready = Darwin.poll(&pfd, 1, 150)
    #expect(ready == 0)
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
    await model.waitForReload()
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
    let (model, store, folder) = try makeModel(close: { closedCount.withLock { $0 += 1 } })
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(text("hello world"))
    model.activate()
    await model.waitForReload()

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
    await model.waitForReload()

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
    let (model, store, folder) = try makeModel(pasteText: { text, _ in pasted.withLock { $0.append(text) } })
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(
        ClipCapture(
            kind: .colour, content: "#2A6DF0",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("#2A6DF0".utf8))]
        )
    )
    model.activate()
    await model.waitForReload()

    // Not consumed while colour transform is inactive.
    #expect(!model.handleKeyDown(keyCode: 18, charactersIgnoringModifiers: "1", modifiers: .option))
    #expect(pasted.withLock { $0 }.isEmpty)

    // Activate colour transform, then paste HEX (⌥1) and RGB (⌥2).
    model.toggleTransform("colour")
    await model.waitForTransforms()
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
    let (model, store, folder) = try makeModel(openURL: { url in opened.withLock { $0.append(url) } })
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
    await model.waitForReload()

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

@MainActor
@Test func commandRTogglesRevealOnMaskedClipOnly() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let now = Date()
    let plainId = try await store.insert(text("plain clip"), now: now)
    let secretId = try await store.insert(maskedJWT(), now: now.addingTimeInterval(10))

    model.activate()
    await model.waitForReload()
    #expect(model.selectedId == secretId)
    #expect(model.revealedClipId == nil)

    #expect(model.handleKeyDown(keyCode: 15, charactersIgnoringModifiers: "r", modifiers: .command))
    #expect(model.revealedClipId == secretId)

    #expect(model.handleKeyDown(keyCode: 15, charactersIgnoringModifiers: "r", modifiers: .command))
    #expect(model.revealedClipId == nil)

    model.select(plainId)
    #expect(!model.handleKeyDown(keyCode: 15, charactersIgnoringModifiers: "r", modifiers: .command))
    #expect(model.revealedClipId == nil)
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

private func imageClip() -> ClipCapture {
    ClipCapture(
        kind: .image,
        content: nil,
        representations: [.init(uti: "public.png", data: Data([0x89, 0x50, 0x4E, 0x47]))]
    )
}

@MainActor
@Test func ocrStatusTransitionsAndRetryClearsFailure() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let suiteName = "pano-ocr-test-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let prefs = Preferences(defaults: defaults)
    prefs.ocrEnabled = false
    model.prefs = prefs

    let imageId = try await store.insert(imageClip())
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.recognizeText = { _ in
        try? await Task.sleep(for: .milliseconds(40))
        return .failed
    }
    model.toggleOCR()
    #expect(model.ocrEnabled)
    #expect(model.ocrStatus(for: imageId) == .scanning)

    try await Task.sleep(for: .milliseconds(90))
    #expect(model.ocrStatus(for: imageId) == .failed)

    model.recognizeText = { _ in
        try? await Task.sleep(for: .milliseconds(40))
        return .empty
    }
    model.retryOCR(for: imageId)
    #expect(model.ocrStatus(for: imageId) == .scanning)

    try await Task.sleep(for: .milliseconds(90))
    #expect(model.ocrStatus(for: imageId) == .empty)

    model.recognizeText = { _ in .text("Detected text") }
    model.retryOCR(for: imageId)
    try await Task.sleep(for: .milliseconds(80))
    #expect(model.ocrStatus(for: imageId) == nil)
    #expect(model.selectedItem?.ocrText == "Detected text")
}

@MainActor
@Test func staleOCRResultIgnoredOnSelectionChangeAndDelete() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let suiteName = "pano-ocr-cancel-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let prefs = Preferences(defaults: defaults)
    prefs.ocrEnabled = true
    model.prefs = prefs

    let now = Date()
    let textId = try await store.insert(text("plain"), now: now)
    let imageId = try await store.insert(imageClip(), now: now.addingTimeInterval(10))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.selectedId == imageId)

    model.recognizeText = { _ in
        try? await Task.sleep(for: .milliseconds(60))
        return .failed
    }
    model.retryOCR(for: imageId)
    #expect(model.ocrStatus(for: imageId) == .scanning)

    model.select(textId)
    #expect(model.ocrStatus(for: imageId) == nil)
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.ocrStatus(for: imageId) == nil)

    model.select(imageId)
    model.retryOCR(for: imageId)
    #expect(model.ocrStatus(for: imageId) == .scanning)

    model.deleteItem(imageId)
    #expect(model.ocrStatus(for: imageId) == nil)
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.ocrStatus(for: imageId) == nil)
}

@MainActor
@Test func activateTriggersSingleReloadWithActiveFilters() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let clipId = try await store.insert(
        ClipCapture(
            kind: .text,
            content: "alpha",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("alpha".utf8))],
            sourceBundleId: "com.apple.Safari",
            sourceName: "Safari"
        )
    )
    let boardId = try await store.createPinboard(name: "Work", colour: "#2A6DF0", icon: nil)
    try await store.addToPinboard(clipId: clipId, pinboardId: boardId)

    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.query = "alpha"
    model.selectApp("com.apple.Safari")
    model.selectPinboard(boardId)

    var reloads = 0
    model.onReload = { _ in reloads += 1 }
    model.activate()
    #expect(reloads == 1)
    #expect(model.query.isEmpty)
    #expect(model.selectedAppId == nil)
    #expect(model.selectedPinboardId == nil)
}

@MainActor
@Test func ocrTextIsStoredAfterSelectionMovesAway() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    let suiteName = "pano-ocr-keep-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let prefs = Preferences(defaults: defaults)
    prefs.ocrEnabled = true
    model.prefs = prefs

    let now = Date()
    let textId = try await store.insert(text("plain"), now: now)
    let imageId = try await store.insert(imageClip(), now: now.addingTimeInterval(10))
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    model.recognizeText = { _ in
        try? await Task.sleep(for: .milliseconds(40))
        return .text("kernel panic")
    }
    model.retryOCR(for: imageId)
    model.select(textId)
    try await Task.sleep(for: .milliseconds(120))
    #expect(try await store.search("kernel").map(\.id) == [imageId])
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
    await model.waitForTransforms()
    #expect(model.revealedClipId == jwtId)
    #expect(model.availableTransforms.contains(where: { $0.id == "jwt" }))

    model.toggleTransform("jwt")
    await model.waitForTransforms()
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
    await model.waitForTransforms()
    model.toggleTransform("jwt")
    await model.waitForTransforms()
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
    await model.waitForTransforms()
    model.toggleTransform("jwt")
    await model.waitForTransforms()
    model.hideRevealed()
    #expect(model.revealedClipId == nil)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)
    #expect(model.availableTransforms.isEmpty)

    // 3. Panel hide (deactivate) clears reveal and active transform.
    model.revealSelected()
    await model.waitForTransforms()
    model.toggleTransform("jwt")
    await model.waitForTransforms()
    model.deactivate()
    #expect(model.revealedClipId == nil)
    #expect(model.activeTransformId == nil)
    #expect(model.transformOutput == nil)

    // 4. Inactivity timer automatically re-hides and clears transform state.
    model.revealSelected()
    await model.waitForTransforms()
    model.toggleTransform("jwt")
    await model.waitForTransforms()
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
    #expect(MaskedCopy.previewTitle(for: .secret, bundle: trBundle) == "Gizlenmiş bilgi")
    #expect(MaskedCopy.previewTitle(for: .financial, bundle: trBundle) == "Gizlenmiş finansal veri")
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
