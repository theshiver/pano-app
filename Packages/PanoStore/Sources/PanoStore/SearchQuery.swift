import Foundation

/// A parsed search string (docs/02-architecture.md). The raw text is turned into this struct and
/// SQL is built from it with bound parameters — user input is never concatenated into SQL.
///
/// - bare words        → FTS5 prefix match over content and OCR text
/// - `app:<x>`         → source bundle id or name contains x
/// - `type:<kind>`     → the clip kind
/// - `pinned:`         → pinned only
/// - `>7d` / `<2h`     → older than / newer than an age (d, h, m)
public struct SearchQuery: Equatable, Sendable {
    public var terms: String = ""
    public var app: String?
    public var kind: Clip.Kind?
    public var pinnedOnly = false
    public var olderThan: TimeInterval?
    public var newerThan: TimeInterval?
    /// Set by the panel's rail, not parsed from text.
    public var pinboardId: Int64?
    /// Exact bundle identifier set by the panel's app rail, not parsed from text.
    public var sourceBundleId: String?

    public var hasFilters: Bool {
        app != nil || kind != nil || pinnedOnly || olderThan != nil || newerThan != nil
            || pinboardId != nil || sourceBundleId != nil
    }

    public init(parsing raw: String) {
        var termWords: [String] = []
        for token in Self.tokenize(raw) {
            let lowered = token.lowercased()
            if let value = Self.value(token, prefix: "app:") {
                app = value
            } else if let value = Self.value(token, prefix: "type:"), let k = Self.kind(value) {
                kind = k
            } else if lowered == "pinned:" || lowered == "pinned:true" {
                pinnedOnly = true
            } else if token.hasPrefix(">"), let age = Self.age(token.dropFirst()) {
                olderThan = age
            } else if token.hasPrefix("<"), let age = Self.age(token.dropFirst()) {
                newerThan = age
            } else {
                termWords.append(token)
            }
        }
        terms = termWords.joined(separator: " ")
    }

    private static func tokenize(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?

        for ch in raw {
            if let active = quote {
                current.append(ch)
                if ch == active {
                    quote = nil
                }
            } else if ch.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                let canOpenQuote = current.isEmpty || current.last == ":"
                current.append(ch)
                if canOpenQuote, ch == "\"" || ch == "'" {
                    quote = ch
                }
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func value(_ token: String, prefix: String) -> String? {
        guard token.count >= prefix.count,
            token.prefix(prefix.count).lowercased() == prefix
        else { return nil }
        var v = String(token.dropFirst(prefix.count))
        if let first = v.first, first == "\"" || first == "'" {
            if v.count >= 2, v.last == first {
                v = String(v.dropFirst().dropLast())
            } else {
                v = String(v.dropFirst())
            }
        }
        return v.isEmpty ? nil : v
    }

    private static func kind(_ value: String) -> Clip.Kind? {
        switch value.lowercased() {
        case "text": return .text
        case "richtext", "rich": return .richtext
        case "code": return .code
        case "url", "link": return .url
        case "colour", "color": return .colour
        case "image", "img": return .image
        case "file": return .file
        default: return nil
        }
    }

    /// "7d", "2h", "30m" → seconds. Unknown units return nil.
    private static func age(_ text: Substring) -> TimeInterval? {
        guard let unit = text.last, let number = Double(text.dropLast()) else { return nil }
        switch unit.lowercased() {
        case "d": return number * 86_400
        case "h": return number * 3_600
        case "m": return number * 60
        default: return nil
        }
    }
}
