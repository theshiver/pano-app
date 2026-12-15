import Foundation

/// Result of attempting to register or unregister Pano as a macOS login item.
public struct LaunchAtLoginResult: Sendable, Equatable {
    public let isEnabled: Bool
    public let message: String?
    public let requiresApproval: Bool

    public init(isEnabled: Bool, message: String? = nil, requiresApproval: Bool = false) {
        self.isEnabled = isEnabled
        self.message = message
        self.requiresApproval = requiresApproval
    }
}
