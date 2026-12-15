import Foundation

/// Cleans text pasted from PDFs and the web: normalises line endings, removes soft hyphens, collapses
/// runs of spaces, strips trailing whitespace, and caps blank-line runs. Offered only when there is
/// something to clean (docs/01-product.md).
public struct CleanTransform: Transform {
    public let id = "clean"
    public let title = "Clean"
    public init() {}

    private static let spacesAndTabs = #/[ \t]+/#
    private static let trailingSpacesBeforeNewline = #/ *\n/#
    private static let excessNewlines = #/\n{3,}/#

    public func applies(to text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard let first = scalars.first, let last = scalars.last else { return false }
        if String.isWhitespaceOrNewline(first) || String.isWhitespaceOrNewline(last) {
            return true
        }
        var prevWasSpace = false
        var newlineRun = 0
        for scalar in scalars {
            switch scalar.value {
            case 0x0D, 0x09, 0xAD:  // \r, \t, soft hyphen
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
        }
        return false
    }

    public func apply(_ input: String) throws -> TransformOutput {
        TransformOutput(cleaned(input))
    }

    private func cleaned(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        s = s.replacingOccurrences(of: "\u{00AD}", with: "")  // soft hyphen
        s = s.replacing(Self.spacesAndTabs, with: " ")
        s = s.replacing(Self.trailingSpacesBeforeNewline, with: "\n")  // trailing spaces
        s = s.replacing(Self.excessNewlines, with: "\n\n")  // blank-line runs
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
