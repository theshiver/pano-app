import Carbon.HIToolbox
import Foundation

/// Outcome of registering the global Carbon hotkey (`InstallEventHandler` + `RegisterEventHotKey`).
public enum HotKeyRegistrationStatus: Equatable, Sendable {
    /// Both the Carbon event handler and hotkey registration succeeded.
    case registered
    /// Another app or macOS already holds this shortcut (`eventHotKeyExistsErr`, -9878).
    case conflict(shortcut: String)
    /// Carbon rejected handler installation or hotkey registration with another `OSStatus`.
    case failed(osStatus: Int32)

    /// Carbon `eventHotKeyExistsErr` constant (-9878).
    public static let conflictOSStatus: Int32 = Int32(eventHotKeyExistsErr)

    /// Maps the `OSStatus` results of `InstallEventHandler` and `RegisterEventHotKey`.
    public static func from(
        handlerStatus: Int32,
        hotKeyStatus: Int32,
        shortcut: String
    ) -> HotKeyRegistrationStatus {
        if handlerStatus != 0 {
            return .failed(osStatus: handlerStatus)
        }
        if hotKeyStatus == 0 {
            return .registered
        }
        if hotKeyStatus == conflictOSStatus {
            return .conflict(shortcut: shortcut)
        }
        return .failed(osStatus: hotKeyStatus)
    }

    public var isRegistered: Bool {
        self == .registered
    }

    public var isConflict: Bool {
        if case .conflict = self { return true }
        return false
    }

    public func statusMessage(for shortcut: String) -> String {
        switch self {
        case .registered:
            return String(localized: "\(shortcut) is ready.", bundle: .module)
        case .conflict(let conflicting):
            return String(
                localized: "\(conflicting) is already used by another app. Click to choose a different shortcut.",
                bundle: .module
            )
        case .failed(let osStatus):
            let code = String(osStatus)
            return String(
                localized: "Could not register \(shortcut) (error \(code)). Click to choose another shortcut.",
                bundle: .module
            )
        }
    }

    public var menuWarningTitle: String? {
        switch self {
        case .registered:
            return nil
        case .conflict(let shortcut):
            return String(localized: "Shortcut \(shortcut) is in use — Change…", bundle: .module)
        case .failed:
            return String(localized: "Shortcut unavailable — Change…", bundle: .module)
        }
    }
}
