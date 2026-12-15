import Foundation

/// Decodes a JWT into its header and payload JSON. Offered only for a real three-part token.
public struct JWTTransform: Transform {
    public let id = "jwt"
    public let title = "JWT"
    public init() {}

    public func applies(to text: String) -> Bool {
        parts(of: text) != nil
    }

    public func apply(_ input: String) throws -> TransformOutput {
        guard let (header, payload) = parts(of: input) else { throw TransformError.notApplicable }
        return TransformOutput("// header\n\(header)\n\n// payload\n\(payload)")
    }

    private func parts(of text: String) -> (header: String, payload: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let (headerData, payloadSegment) = ContentHeuristics.jwtHeaderParts(in: trimmed),
            let header = try? ContentHeuristics.prettyPrintJSON(headerData),
            let payloadData = ContentHeuristics.base64urlDecode(payloadSegment),
            let payload = try? ContentHeuristics.prettyPrintJSON(payloadData)
        else { return nil }
        return (header, payload)
    }
}
