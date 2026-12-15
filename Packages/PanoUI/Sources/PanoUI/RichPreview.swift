import AppKit
import Foundation

/// Renders RTF/HTML clips and Markdown HTML previews via AppKit's importers while stripping
/// hard-coded colours and normalising extreme font sizes for the preview pane.
public enum RichPreview {
    static let utis: Set<String> = ["public.rtf", "public.html"]
    private static let allowedElements: Set<String> = [
        "p", "br", "div", "span", "b", "strong", "i", "em", "u", "s", "del",
        "code", "pre", "blockquote", "ul", "ol", "li",
        "h1", "h2", "h3", "h4", "h5", "h6", "a", "hr",
        "table", "thead", "tbody", "tr", "th", "td", "sub", "sup",
    ]

    private static let voidElements: Set<String> = ["br", "hr"]

    private static let droppedElements: Set<String> = [
        "img", "link", "style", "script", "noscript", "iframe", "frame", "frameset",
        "object", "embed", "audio", "video", "source", "track", "picture", "svg",
        "math", "meta", "base", "form", "input", "applet", "head", "title", "template",
        "param",
    ]

    private static let allowedURLSchemes: Set<String> = ["http", "https", "mailto"]

    @MainActor
    public static func prewarm() {
        _ = attributed(html: "<p>a</p>")
        _ = NSAttributedString(rtf: Data("{\\rtf1\\ansi a}".utf8), documentAttributes: nil)
    }

    static func attributed(payload: [(uti: String, data: Data)]) -> AttributedString? {
        if let rtf = payload.first(where: { $0.uti == "public.rtf" })?.data,
            let rendered = NSMutableAttributedString(rtf: rtf, documentAttributes: nil)
        {
            cleanAndNormalize(rendered)
            return AttributedString(rendered)
        }
        if let html = payload.first(where: { $0.uti == "public.html" })?.data,
            let string = String(data: html, encoding: .utf8)
        {
            return attributed(html: string)
        }
        return nil
    }

    static func attributed(html: String) -> AttributedString? {
        guard let sanitized = sanitizeHTML(html) else { return nil }
        let styled = "<style>body{font:13px -apple-system;} code{font:12px Menlo;}</style>" + sanitized
        guard
            let rendered = try? NSMutableAttributedString(
                data: Data(styled.utf8),
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue,
                ],
                documentAttributes: nil)
        else { return nil }
        cleanAndNormalize(rendered)
        return AttributedString(rendered)
    }

    static func sanitizeHTML(_ html: String) -> String? {
        if html.isEmpty { return "" }
        guard !html.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        guard
            let document = try? XMLDocument(
                xmlString: html,
                options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
            let root = document.rootElement()
        else { return nil }
        var output = ""
        appendSanitized(node: root, to: &output)
        return output
    }

    private static func appendSanitized(node: XMLNode, to output: inout String) {
        switch node.kind {
        case .text:
            if let text = node.stringValue {
                output += escapeText(text)
            }
        case .element:
            guard let element = node as? XMLElement, let tag = element.name?.lowercased() else { return }
            if droppedElements.contains(tag) { return }
            if allowedElements.contains(tag) {
                if voidElements.contains(tag) {
                    output += "<\(tag)>"
                    return
                }
                let attrs = sanitizedAttributes(for: element, tag: tag)
                output += "<\(tag)\(attrs)>"
                for child in element.children ?? [] {
                    appendSanitized(node: child, to: &output)
                }
                output += "</\(tag)>"
            } else {
                for child in element.children ?? [] {
                    appendSanitized(node: child, to: &output)
                }
            }
        default:
            break
        }
    }

    private static func sanitizedAttributes(for element: XMLElement, tag: String) -> String {
        guard let attributes = element.attributes, !attributes.isEmpty else { return "" }
        var result = ""
        for attribute in attributes {
            guard let name = attribute.name?.lowercased(), let rawValue = attribute.stringValue else { continue }
            if tag == "a", name == "href", let safeHref = sanitizedHref(rawValue) {
                result += " href=\"\(escapeAttribute(safeHref))\""
            } else if tag == "td" || tag == "th", name == "colspan" || name == "rowspan" {
                let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if let span = Int(trimmed), span > 0 {
                    result += " \(name)=\"\(span)\""
                }
            }
        }
        return result
    }

    private static func sanitizedHref(_ rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        guard allowedURLSchemes.contains(scheme) else { return nil }
        return trimmed
    }

    private static func escapeText(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func escapeAttribute(_ value: String) -> String {
        escapeText(value)
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func cleanAndNormalize(_ rendered: NSMutableAttributedString) {
        let full = NSRange(location: 0, length: rendered.length)
        rendered.removeAttribute(.foregroundColor, range: full)
        rendered.removeAttribute(.backgroundColor, range: full)
        rendered.enumerateAttribute(.font, in: full) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let clamped = min(max(font.pointSize, 12.0), 17.5)
            guard abs(clamped - font.pointSize) > 0.1 else { return }
            if let resized = NSFont(descriptor: font.fontDescriptor, size: clamped) {
                rendered.addAttribute(.font, value: resized, range: range)
            }
        }
    }
}
