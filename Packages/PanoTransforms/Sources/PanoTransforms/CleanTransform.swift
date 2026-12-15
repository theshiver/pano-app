import Foundation

/// Cleans text pasted from PDFs and the web: normalises line endings, removes soft hyphens, collapses
/// runs of spaces, strips trailing whitespace, and caps blank-line runs. Offered only when there is
/// something to clean (docs/01-product.md).
public struct CleanTransform: Transform {
    public let id = "clean"
    public let title = "Clean"
    public init() {}

    public func applies(to text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard let first = scalars.first, let last = scalars.last else { return false }
        if String.isWhitespaceOrNewline(first) || String.isWhitespaceOrNewline(last) {
            return true
        }
        return text.utf8.withContiguousStorageIfAvailable { Self.scanBytes($0) }
            ?? Self.scanBytes(text.utf8)
    }

    private static func scanBytes<C: Collection>(_ bytes: C) -> Bool where C.Element == UInt8 {
        var prevWasSpace = false
        var prevByte: UInt8 = 0
        var newlineRun = 0
        for byte in bytes {
            switch byte {
            case 0x0D, 0x09:  // \r, \t
                return true
            case 0xAD where prevByte == 0xC2:  // U+00AD soft hyphen (UTF-8: C2 AD)
                return true
            case 0x20:  // ' '
                if prevWasSpace { return true }
                prevWasSpace = true
                newlineRun = 0
            case 0x0A:  // '\n'
                if prevWasSpace { return true }
                newlineRun += 1
                if newlineRun >= 3 { return true }
            default:
                prevWasSpace = false
                newlineRun = 0
            }
            prevByte = byte
        }
        return false
    }

    public func apply(_ input: String) throws -> TransformOutput {
        TransformOutput(cleaned(input))
    }

    private func cleaned(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        s = s.replacingOccurrences(of: "\u{00AD}", with: "")  // soft hyphen
        s = s.replacing(#/[ \t]+/#, with: " ")
        s = s.replacing(#/ *\n/#, with: "\n")  // trailing spaces
        s = s.replacing(#/\n{3,}/#, with: "\n\n")  // blank-line runs
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
