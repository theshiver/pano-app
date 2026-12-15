import Foundation

/// Decodes base64 text to UTF-8. Offered only when the text is valid base64 that decodes to
/// readable text (so it does not show for arbitrary strings).
public struct Base64Transform: Transform {
    public let id = "b64"
    public let title = "Base64"
    public init() {}

    public func applies(to text: String) -> Bool {
        decoded(from: text) != nil
    }

    public func apply(_ input: String) throws -> TransformOutput {
        guard let text = decoded(from: input) else { throw TransformError.notApplicable }
        return TransformOutput(text)
    }

    private static func isBase64Byte(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A)  // A-Z
            || (byte >= 0x61 && byte <= 0x7A)  // a-z
            || (byte >= 0x30 && byte <= 0x39)  // 0-9
            || byte == 0x2B  // +
            || byte == 0x2F  // /
            || byte == 0x3D  // =
    }

    private func decoded(from text: String) -> String? {
        let t = text.trimmedWhitespaceAndNewlines()
        let utf8 = t.utf8
        guard utf8.count >= 8, utf8.count % 4 == 0, utf8.allSatisfy(Self.isBase64Byte) else { return nil }
        guard let data = Data(base64Encoded: Data(utf8)), let string = String(data: data, encoding: .utf8),
            !string.isEmpty, string != t
        else { return nil }
        // Require the decoded text to be mostly printable, so random base64-looking IDs don't match.
        var printableCount = 0
        var totalCount = 0
        for scalar in string.unicodeScalars {
            totalCount += 1
            if !scalar.properties.isDefaultIgnorableCodePoint
                && (scalar.value >= 32 || scalar == "\n" || scalar == "\t")
            {
                printableCount += 1
            }
        }
        return totalCount > 0 && Double(printableCount) / Double(totalCount) > 0.9 ? string : nil
    }
}
