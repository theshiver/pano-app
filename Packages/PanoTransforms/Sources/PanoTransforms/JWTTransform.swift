import Foundation

/// Decodes a JWT into its header and payload JSON. Offered only for a real three-part token.
public struct JWTTransform: Transform {
    public let id = "jwt"
    public let title = "JWT"
    public init() {}

    public func applies(to text: String) -> Bool {
        let t = text.trimmedWhitespaceAndNewlines()
        guard let (_, _, payloadSegment) = ContentHeuristics.jwtHeaderSlices(in: t),
            let payloadData = ContentHeuristics.base64urlDecode(payloadSegment)
        else { return false }
        return (try? JSONSerialization.jsonObject(with: payloadData)) != nil
    }

    public func apply(_ input: String) throws -> TransformOutput {
        let t = input.trimmedWhitespaceAndNewlines()
        guard let (_, headerObject, payloadSegment) = ContentHeuristics.jwtHeaderSlices(in: t),
            let header = try? ContentHeuristics.prettyPrintJSONObject(headerObject),
            let payloadData = ContentHeuristics.base64urlDecode(payloadSegment),
            let payload = try? ContentHeuristics.prettyPrintJSON(payloadData)
        else { throw TransformError.notApplicable }
        return TransformOutput("// header\n\(header)\n\n// payload\n\(payload)")
    }
}
