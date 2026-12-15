import Foundation
import PanoStore

/// Decides a clip's `kind` from the representations present and the text, in the priority
/// order fixed by docs/02-architecture.md: colour → url → file → image → rich text → plain text.
public enum ClipClassifier {
    private static let scanByteLimit = 8_192
    private static let jsonParseByteLimit = 65_536
    private static let urlByteLimit = 8_192

    private static let codeSignals = [
        "function ", "=>", "const ", "let ", "var ", "def ", "func ", "class ", "import ",
        "#include", "public ", "private ", "return ", "</", "/>", "() {", ") {", "){", "};",
    ]

    public static func kind(utis: Set<String>, text: String?) -> Clip.Kind {
        let trimmed = text.map(trimWhitespaceAndNewlines)

        if let trimmed, isColour(trimmed) { return .colour }
        if let trimmed, isURL(trimmed) { return .url }
        if utis.contains(PasteboardUTIs.fileURL) { return .file }
        if !utis.isDisjoint(with: PasteboardUTIs.imageUTIs) { return .image }
        // Code detection comes before rich text: editors and IDEs put RTF/HTML on the pasteboard
        // alongside the plain code, so checking richtext first would hide every copied snippet.
        if let trimmed {
            let sample = boundedPrefix(trimmed, maxUTF8Bytes: scanByteLimit)
            if isMarkdown(sample) || isCode(trimmed, sample: sample) { return .code }
        }
        if utis.contains(PasteboardUTIs.rtf) || utis.contains(PasteboardUTIs.html) { return .richtext }
        return .text
    }

    /// Hex (`#rgb`, `#rrggbb`, `#rrggbbaa`) or a `rgb()/rgba()/hsl()/hsla()` function. A minimal
    /// check; the full colour transform (weeks 5–6) parses more, but the kind only needs this.
    static func isColour(_ text: Substring) -> Bool {
        if text.first == "#" {
            // Longest valid hex colour is "#rrggbbaa" (9 ASCII bytes).
            guard text.utf8.count <= 9 else { return false }
            let body = text.dropFirst()
            let count = body.count
            return (count == 3 || count == 4 || count == 6 || count == 8) && body.allSatisfy(\.isHexDigit)
        }
        guard text.last == ")" else { return false }
        for fn in ["rgb(", "rgba(", "hsl(", "hsla("] where hasASCIIPrefix(text, matching: fn) {
            return true
        }
        return false
    }

    /// Raw Markdown source (a README, a brief): two or more lines opening with a heading, list, quote
    /// or fence marker. Checked before code because prose about code trips the code signals.
    static func isMarkdown(_ text: Substring) -> Bool {
        let pattern = /(?m)^ {0,3}(#{1,6} |[-*+] |\d+\. |> |```)/
        guard let first = text.firstMatch(of: pattern) else { return false }
        // Advance past the next line break so `(?m)^` cannot match mid-line on the same line.
        guard let lineBreak = text[first.range.upperBound...].firstIndex(where: \.isNewline) else {
            return false
        }
        let rest = text[text.index(after: lineBreak)...]
        return rest.firstMatch(of: pattern) != nil
    }

    /// Conservative code detection: strong structural signals so ordinary prose is not misclassified.
    /// JSON is left as text (its transform handles it); this is for source snippets.
    static func isCode(_ text: Substring, sample: Substring? = nil) -> Bool {
        guard text.utf8.count >= 12,
            text.index(text.startIndex, offsetBy: 12, limitedBy: text.endIndex) != nil
        else { return false }
        if text.hasPrefix("#!") { return true }

        let sample = sample ?? boundedPrefix(text, maxUTF8Bytes: scanByteLimit)

        let isBraceJSON = text.first == "{" && text.last == "}"
        let isBracketJSON = text.first == "[" && text.last == "]"
        if isBraceJSON || isBracketJSON {
            if text.utf8.count <= jsonParseByteLimit {
                if (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil {
                    return false  // data, not code
                }
            } else if looksLikeJSONPrefix(sample, isObject: isBraceJSON) {
                return false  // oversized JSON data, not code
            }
        }

        var hits = 0
        for signal in codeSignals where sample.contains(signal) {
            hits += 1
            if hits >= 2 { return true }
        }

        // A statement keyword at line start plus a clause word; substring matches alone hit ordinary prose.
        if sample.contains(/(?m)^\s*(select|insert into|update|delete from)\b/.ignoresCase()),
            sample.contains(/\s(from|where|set|values)\s/.ignoresCase())
        {
            return true
        }

        let neededCodeyLines = hits >= 1 ? 1 : 3
        var codeyLines = 0
        var lineStart = sample.startIndex
        while lineStart < sample.endIndex {
            let lineEnd = sample[lineStart...].firstIndex(where: \.isNewline) ?? sample.endIndex
            if lineEndsWithCodePunctuation(sample[lineStart..<lineEnd]) {
                codeyLines += 1
                if codeyLines >= neededCodeyLines { return true }
            }
            lineStart = lineEnd < sample.endIndex ? sample.index(after: lineEnd) : sample.endIndex
        }
        return false
    }

    /// The whole string is a single http/https/ftp/mailto URL with a host, no embedded whitespace.
    static func isURL(_ text: Substring) -> Bool {
        guard text.utf8.count <= urlByteLimit else { return false }
        guard
            hasASCIIPrefix(text, matching: "http:")
                || hasASCIIPrefix(text, matching: "https:")
                || hasASCIIPrefix(text, matching: "ftp:")
                || hasASCIIPrefix(text, matching: "mailto:")
        else { return false }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: String(text)) else { return false }
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "mailto" { return url.absoluteString.contains("@") }
        return ["http", "https", "ftp"].contains(scheme) && (url.host?.isEmpty == false)
    }

    private static func trimWhitespaceAndNewlines(_ text: String) -> Substring {
        var start = text.startIndex
        let end = text.endIndex
        while start < end, text[start].isWhitespace || text[start].isNewline {
            text.formIndex(after: &start)
        }
        var tail = end
        while tail > start {
            let prev = text.index(before: tail)
            if text[prev].isWhitespace || text[prev].isNewline {
                tail = prev
            } else {
                break
            }
        }
        return text[start..<tail]
    }

    private static func boundedPrefix(_ text: Substring, maxUTF8Bytes: Int) -> Substring {
        guard text.utf8.count > maxUTF8Bytes else { return text }
        var utf8End = text.utf8.index(text.utf8.startIndex, offsetBy: maxUTF8Bytes)
        while utf8End > text.utf8.startIndex {
            if let charIndex = String.Index(utf8End, within: text) {
                return text[..<charIndex]
            }
            text.utf8.formIndex(before: &utf8End)
        }
        return text[..<text.startIndex]
    }

    private static func hasASCIIPrefix(_ text: Substring, matching lowercasedASCII: String) -> Bool {
        let textUTF8 = text.utf8
        let prefixUTF8 = lowercasedASCII.utf8
        guard textUTF8.count >= prefixUTF8.count else { return false }
        var idx = textUTF8.startIndex
        for expected in prefixUTF8 {
            let byte = textUTF8[idx]
            let lowered = (byte >= 65 && byte <= 90) ? byte + 32 : byte
            if lowered != expected { return false }
            textUTF8.formIndex(after: &idx)
        }
        return true
    }

    private static func lineEndsWithCodePunctuation(_ line: Substring) -> Bool {
        var idx = line.endIndex
        while idx > line.startIndex {
            let prev = line.index(before: idx)
            let ch = line[prev]
            if ch.isWhitespace {
                idx = prev
                continue
            }
            return ch == ";" || ch == "{" || ch == "}"
        }
        return false
    }

    private static func looksLikeJSONPrefix(_ sample: Substring, isObject: Bool) -> Bool {
        guard !sample.isEmpty else { return false }
        if isObject {
            return looksLikeJSONObjectPrefix(sample, from: sample.startIndex)
        }
        let afterBracket = skipJSONWhitespace(sample, from: sample.index(after: sample.startIndex))
        guard afterBracket < sample.endIndex else { return false }
        let ch = sample[afterBracket]
        if ch == "{" {
            return looksLikeJSONObjectPrefix(sample, from: afterBracket)
        }
        if ch == "[" || ch == "]" {
            return true
        }
        if ch == "\"" {
            guard let afterString = scanJSONStringEnd(sample, from: afterBracket) else { return false }
            let next = skipJSONWhitespace(sample, from: afterString)
            return next < sample.endIndex && (sample[next] == "," || sample[next] == "]")
        }
        // Primitive array element: number, boolean, or null followed by `,` or `]`.
        var idx = afterBracket
        while idx < sample.endIndex {
            let c = sample[idx]
            if c == "," || c == "]" || c.isWhitespace || c.isNewline { break }
            sample.formIndex(after: &idx)
        }
        let token = sample[afterBracket..<idx]
        let isPrimitive =
            token == "true" || token == "false" || token == "null"
            || (token.first.map { $0 == "-" || $0.isASCII && $0.isNumber } ?? false)
        guard isPrimitive else { return false }
        let next = skipJSONWhitespace(sample, from: idx)
        return next < sample.endIndex && (sample[next] == "," || sample[next] == "]")
    }

    private static func looksLikeJSONObjectPrefix(_ sample: Substring, from braceIndex: Substring.Index) -> Bool {
        let keyStart = skipJSONWhitespace(sample, from: sample.index(after: braceIndex))
        guard keyStart < sample.endIndex else { return false }
        if sample[keyStart] == "}" { return true }
        guard sample[keyStart] == "\"",
            let afterKey = scanJSONStringEnd(sample, from: keyStart)
        else { return false }
        let colonIndex = skipJSONWhitespace(sample, from: afterKey)
        return colonIndex < sample.endIndex && sample[colonIndex] == ":"
    }

    private static func skipJSONWhitespace(_ sample: Substring, from start: Substring.Index) -> Substring.Index {
        var idx = start
        while idx < sample.endIndex, sample[idx].isWhitespace || sample[idx].isNewline {
            sample.formIndex(after: &idx)
        }
        return idx
    }

    private static func scanJSONStringEnd(_ sample: Substring, from quoteIndex: Substring.Index) -> Substring.Index? {
        var idx = sample.index(after: quoteIndex)
        var escaped = false
        while idx < sample.endIndex {
            let ch = sample[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                return sample.index(after: idx)
            } else if ch.isNewline {
                return nil
            }
            sample.formIndex(after: &idx)
        }
        return nil
    }
}
