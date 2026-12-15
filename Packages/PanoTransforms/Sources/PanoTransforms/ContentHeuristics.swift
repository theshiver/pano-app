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
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[" else { return false }
        return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil
    }

    /// Pretty-prints a JSON payload with sorted keys and unescaped slashes.
    public static func prettyPrintJSON(_ data: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data)
        let pretty = try JSONSerialization.data(
            withJSONObject: object, options: jsonPrettyPrintOptions
        )
        return String(decoding: pretty, as: UTF8.self)
    }

    /// Decodes a base64url string (RFC 4648 §5) with optional missing padding.
    public static func base64urlDecode(_ string: String) -> Data? {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        return Data(base64Encoded: base64)
    }

    /// Splits a single-token three-segment JWT and validates that its base64url header decodes
    /// to a JSON dictionary containing an `"alg"` key.
    public static func jwtHeaderParts(in text: String) -> (headerData: Data, payloadSegment: String)? {
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let segments = text.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, segments.allSatisfy({ !$0.isEmpty }) else { return nil }
        guard let headerData = base64urlDecode(String(segments[0])),
            let json = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
            json["alg"] != nil
        else { return nil }
        return (headerData, String(segments[1]))
    }

    /// Returns true when `text` is a single three-segment token whose base64url header decodes
    /// to a JSON object with an `"alg"` key.
    public static func hasValidJWTHeader(_ text: String) -> Bool {
        jwtHeaderParts(in: text) != nil
    }
}
