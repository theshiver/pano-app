import Foundation

@MainActor
@Observable
public final class StoreErrorModel {
    public var errorMessage: String
    public let storeFolderPath: String
    public var statusMessage: String?

    public init(errorMessage: String, storeFolderPath: String, statusMessage: String? = nil) {
        self.errorMessage = errorMessage
        self.storeFolderPath = storeFolderPath
        self.statusMessage = statusMessage
    }

    public func updateError(_ message: String) {
        errorMessage = message
        statusMessage = nil
        PanoL10n.announceAccessibility(message)
    }

    public func updateStatus(_ message: String) {
        statusMessage = message
        PanoL10n.announceAccessibility(message)
    }
}
