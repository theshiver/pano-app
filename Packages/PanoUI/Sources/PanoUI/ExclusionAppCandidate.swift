import Foundation

/// A candidate app shown in Settings exclusion pickers (running apps or recent clipboard sources).
public struct ExclusionAppCandidate: Sendable, Identifiable, Equatable {
    public var bundleId: String
    public var displayName: String

    public var id: String { bundleId }

    public init(bundleId: String, displayName: String) {
        self.bundleId = bundleId
        self.displayName = displayName
    }
}
