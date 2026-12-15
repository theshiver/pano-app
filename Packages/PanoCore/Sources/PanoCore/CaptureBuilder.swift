import Foundation
import PanoStore

/// Turns a raw pasteboard read into a `ClipCapture`, or nil when nothing should be recorded.
/// Pure and synchronous so the whole classification path is unit-testable without a real
/// pasteboard. The engine (CaptureEngine) does the AppKit reading and calls this.
public enum CaptureBuilder {
    public struct Input: Sendable {
        public var utis: [String]  // in pasteboard preference order, may include non-whitelisted
        public var data: [String: Data]
        public var sourceBundleId: String?
        public var sourceName: String?

        public init(
            utis: [String], data: [String: Data], sourceBundleId: String? = nil, sourceName: String? = nil
        ) {
            self.utis = utis
            self.data = data
            self.sourceBundleId = sourceBundleId
            self.sourceName = sourceName
        }
    }

    /// Returns nil when the copy carries a concealed/transient marker, or when no whitelisted
    /// representation is present (nothing worth storing).
    /// `maskSecrets` (Settings, off by default) hides API keys/JWTs/card numbers and shortens their retention.
    public static func build(_ input: Input, maskSecrets: Bool = false) -> ClipCapture? {
        guard let filtered = PasteboardUTIs.filteredUTIs(from: input.utis) else { return nil }

        let reps: [ClipCapture.Representation] = filtered.compactMap { uti in
            input.data[uti].map { ClipCapture.Representation(uti: uti, data: $0) }
        }
        guard !reps.isEmpty else { return nil }

        let keptUTIs = Set(reps.map(\.uti))
        let text = input.data[PasteboardUTIs.plainText].flatMap { String(data: $0, encoding: .utf8) }
        let kind = ClipClassifier.kind(utis: keptUTIs, text: text)
        let sensitivity = maskSecrets ? SensitiveScanner.classify(text) : .none

        return ClipCapture(
            kind: kind,
            content: text,
            representations: reps,
            sourceBundleId: input.sourceBundleId,
            sourceName: input.sourceName,
            language: nil,
            sensitivity: sensitivity,
            isMasked: sensitivity != .none
        )
    }
}
