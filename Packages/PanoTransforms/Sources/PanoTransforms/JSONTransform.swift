import Foundation

/// Pretty-prints JSON with sorted keys. Offered only when the text actually parses as JSON.
public struct JSONTransform: Transform {
    public let id = "json"
    public let title = "JSON"
    public init() {}

    public func applies(to text: String) -> Bool {
        ContentHeuristics.isJSON(text)
    }

    public func apply(_ input: String) throws -> TransformOutput {
        let data = Data(input.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        return TransformOutput(try ContentHeuristics.prettyPrintJSON(data))
    }
}
