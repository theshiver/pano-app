import Foundation

/// Decodes a JWT into its header and payload JSON. Offered only for a real three-part token.
public struct JWTTransform: Transform {
    public let id = "jwt"
    public let title = "JWT"
    public init() {}

    public func applies(to text: String) -> Bool {
        let t = text.trimmedWhitespaceAndNewlines()
        guard let (seg0, seg1, _) = Self.splitSegments(t) else { return false }
        guard let headerObject = Self.decodeJSONObject(seg0), Self.containsAlg(headerObject) else { return false }
        return Self.decodeJSONObject(seg1) != nil
    }

    public func apply(_ input: String) throws -> TransformOutput {
        let t = input.trimmedWhitespaceAndNewlines()
        guard let (seg0, seg1, _) = Self.splitSegments(t),
            let headerObject = Self.decodeJSONObject(seg0), Self.containsAlg(headerObject),
            let header = Self.prettyString(from: headerObject),
            let payloadObject = Self.decodeJSONObject(seg1),
            let payload = Self.prettyString(from: payloadObject)
        else { throw TransformError.notApplicable }
        return TransformOutput("// header\n\(header)\n\n// payload\n\(payload)")
    }

    private static func splitSegments(_ t: Substring) -> (Substring, Substring, Substring)? {
        guard let firstDot = t.firstIndex(of: "."), firstDot > t.startIndex else { return nil }
        let afterFirst = t.index(after: firstDot)
        guard afterFirst < t.endIndex, let secondDot = t[afterFirst...].firstIndex(of: "."),
            secondDot > afterFirst
        else { return nil }
        let afterSecond = t.index(after: secondDot)
        guard afterSecond < t.endIndex, t[afterSecond...].firstIndex(of: ".") == nil else { return nil }
        return (t[..<firstDot], t[afterFirst..<secondDot], t[afterSecond...])
    }

    private static func decodeJSONObject(_ base64url: Substring) -> Any? {
        var b = base64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = b.count % 4
        if remainder != 0 {
            b.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: b) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func prettyString(from object: Any) -> String? {
        guard let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else { return nil }
        return String(decoding: pretty, as: UTF8.self)
    }

    private static func containsAlg(_ object: Any) -> Bool {
        if let dict = object as? [String: Any] {
            return dict.contains { key, value in
                key.contains("alg") || containsAlg(value)
            }
        }
        if let array = object as? [Any] {
            return array.contains { containsAlg($0) }
        }
        if let string = object as? String {
            return string.contains("alg")
        }
        return false
    }
}
