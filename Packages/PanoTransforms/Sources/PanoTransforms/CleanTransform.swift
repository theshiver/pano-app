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
        if let result = text.utf8.withContiguousStorageIfAvailable({ Self.scanBuffer($0) }) {
            return result
        }
        return Self.scanUTF8View(text.utf8)
    }

    private static func scanBuffer(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let base = buffer.baseAddress else { return false }
        let count = buffer.count
        var prevWasSpace = false
        var prevByte: UInt8 = 0
        var newlineRun = 0
        var i = 0
        while i < count {
            let byte = base[i]
            if byte == 0x0D || byte == 0x09 || (byte == 0xAD && prevByte == 0xC2) {
                return true
            }
            if byte == 0x20 {
                if prevWasSpace { return true }
                prevWasSpace = true
                newlineRun = 0
            } else if byte == 0x0A {
                if prevWasSpace { return true }
                newlineRun += 1
                if newlineRun >= 3 { return true }
            } else {
                prevWasSpace = false
                newlineRun = 0
            }
            prevByte = byte
            i += 1
        }
        return false
    }

    private static func scanUTF8View(_ utf8: String.UTF8View) -> Bool {
        var prevWasSpace = false
        var prevByte: UInt8 = 0
        var newlineRun = 0
        for byte in utf8 {
            if byte == 0x0D || byte == 0x09 || (byte == 0xAD && prevByte == 0xC2) {
                return true
            }
            if byte == 0x20 {
                if prevWasSpace { return true }
                prevWasSpace = true
                newlineRun = 0
            } else if byte == 0x0A {
                if prevWasSpace { return true }
                newlineRun += 1
                if newlineRun >= 3 { return true }
            } else {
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
