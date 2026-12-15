import AppKit
import Darwin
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
    let sanitized = RichPreview.sanitizeHTML(html)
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
