import Foundation

/// Mirrors `NSPasteboard.AccessBehavior` (macOS 15.4+) with an explicit `.unknown` fallback when
/// querying the pasteboard server times out (docs/04-permissions.md).
public enum PasteboardAccessStatus: Sendable, Equatable {
    case `default`
    case ask
    case alwaysAllow
    case alwaysDeny
    case unknown
}
