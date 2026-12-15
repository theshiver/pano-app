import Foundation

/// Pure text heuristics shared between PanoTransforms and PanoCore.
public enum ContentHeuristics {
    public static let jsonPrettyPrintOptions: JSONSerialization.WritingOptions = [
        .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
    ]

    /// Raw Markdown source (a README, a brief): two or more lines opening with a heading,
    /// list, quote, or fence marker.
    public static func isMarkdown(_ text: String) -> Bool {
        text.ranges(of: /(?m)^ {0,3}(#{1,6} |[-*+] |\d+\. |> |```)/).count >= 2
    }

    /// A SQL statement keyword at line start plus a clause word; substring matches alone hit
    /// ordinary prose.
    public static func isSQL(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains(/(?m)^\s*(select|insert into|update|delete from)\b/)
            && lower.contains(/\s(from|where|set|values|join)\s/)
    }

    /// Returns true when `text` (after trimming surrounding whitespace) starts with `{` or `[`
    /// and parses as a valid JSON object or array.
    public static func isJSON(_ text: String) -> Bool {
        let trimmed = text.trimmedWhitespaceAndNewlines()
        guard let first = trimmed.first, first == "{" || first == "[" else { return false }
        guard let last = trimmed.last, (first == "{" && last == "}") || (first == "[" && last == "]") else {
            return false
        }
        return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil
    }

    /// Pretty-prints a decoded JSON object with sorted keys and unescaped slashes.
    public static func prettyPrintJSONObject(_ object: Any) throws -> String {
        let pretty = try JSONSerialization.data(
            withJSONObject: object, options: jsonPrettyPrintOptions
        )
        return String(decoding: pretty, as: UTF8.self)
    }

    /// Pretty-prints a JSON payload with sorted keys and unescaped slashes.
    public static func prettyPrintJSON(_ data: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data)
        return try prettyPrintJSONObject(object)
    }

    /// Decodes a base64url string (RFC 4648 §5) with optional missing padding.
    public static func base64urlDecode(_ string: String) -> Data? {
        base64urlDecode(string[...])
    }

    static func base64urlDecode(_ string: Substring) -> Data? {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: base64)
    }

    /// Splits a single-token three-segment JWT and validates that its base64url header decodes
    /// to a JSON dictionary containing an `"alg"` key.
    public static func jwtHeaderParts(in text: String) -> (headerData: Data, payloadSegment: String)? {
        guard let (headerData, _, payloadSegment) = jwtHeaderSlices(in: text[...]) else { return nil }
        return (headerData, String(payloadSegment))
    }

    static func jwtHeaderSlices(
        in text: Substring
    ) -> (headerData: Data, headerObject: [String: Any], payloadSegment: Substring)? {
        guard !text.isEmpty else { return nil }
        guard let firstDot = text.firstIndex(of: "."), firstDot > text.startIndex else { return nil }
        let afterFirst = text.index(after: firstDot)
        guard afterFirst < text.endIndex, let secondDot = text[afterFirst...].firstIndex(of: "."),
            secondDot > afterFirst
        else { return nil }
        let afterSecond = text.index(after: secondDot)
        guard afterSecond < text.endIndex, text[afterSecond...].firstIndex(of: ".") == nil else { return nil }
        guard !text.contains(where: \.isWhitespace) else { return nil }
        guard let headerData = base64urlDecode(text[..<firstDot]),
            let json = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
            json["alg"] != nil
        else { return nil }
        return (headerData, json, text[afterFirst..<secondDot])
    }

    /// Returns true when `text` is a single three-segment token whose base64url header decodes
    /// to a JSON object with an `"alg"` key.
    public static func hasValidJWTHeader(_ text: String) -> Bool {
        jwtHeaderSlices(in: text[...]) != nil
    }
}
