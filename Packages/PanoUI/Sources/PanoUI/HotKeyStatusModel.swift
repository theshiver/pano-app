import Foundation

/// Observable holder for the active global hotkey registration outcome so `OnboardingView` and
/// `SettingsView` update immediately when the user records a new shortcut.
@MainActor
@Observable
public final class HotKeyStatusModel {
    public var status: HotKeyRegistrationStatus

    public init(status: HotKeyRegistrationStatus = .registered) {
        self.status = status
    }
}
