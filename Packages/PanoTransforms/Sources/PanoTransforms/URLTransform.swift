import Foundation

/// Percent-decodes a URL when it contains encoded octets, otherwise percent-encodes it. Offered for
/// URL-ish strings and anything already containing `%XX`.
public struct URLTransform: Transform {
    public let id = "url"
    public let title = "URL"
    public init() {}

    public func applies(to text: String) -> Bool {
        let t = text.trimmedWhitespaceAndNewlines()
        guard !t.isEmpty, !t.contains(where: \.isNewline) else { return false }
        if containsPercentEscape(t) { return true }
        return t.contains("://") && t.unicodeScalars.contains(where: Self.needsEncodingScalar)
    }

    public func apply(_ input: String) throws -> TransformOutput {
        let t = input.trimmedWhitespaceAndNewlines()
        let s = String(t)
        if containsPercentEscape(t) {
            return TransformOutput(s.removingPercentEncoding ?? s)
        }
        let encoded = s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
        return TransformOutput(encoded)
    }

    private static func needsEncodingScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            switch scalar.value {
            case 0x09, 0x20, 0x22, 0x3C, 0x3E, 0x5C, 0x5E, 0x60, 0x7B, 0x7C, 0x7D:
                return true
            default:
                return false
            }
        }
        return CharacterSet.whitespaces.contains(scalar)
    }

    private static func isASCIIHexDigit(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39)  // 0-9
            || (byte >= 0x41 && byte <= 0x46)  // A-F
            || (byte >= 0x61 && byte <= 0x66)  // a-f
    }

    private func containsPercentEscape(_ text: Substring) -> Bool {
        let utf8 = text.utf8
        var idx = utf8.startIndex
        while idx < utf8.endIndex {
            if utf8[idx] == 0x25 {  // '%'
                let next1 = utf8.index(after: idx)
                if next1 < utf8.endIndex, Self.isASCIIHexDigit(utf8[next1]) {
                    let next2 = utf8.index(after: next1)
                    if next2 < utf8.endIndex, Self.isASCIIHexDigit(utf8[next2]) {
                        return true
                    }
                }
            }
            utf8.formIndex(after: &idx)
        }
        return false
    }
}
