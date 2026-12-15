import Foundation
import PanoStore

/// Curated macOS password managers seeded into `excluded_app` once on first launch so sensitive
/// copies never enter SQLite out of the box.
public enum DefaultExclusions {
    public static let passwordManagers: [(bundleId: String, displayName: String)] = [
        ("com.apple.Passwords", "Passwords"),
        ("com.apple.keychainaccess", "Keychain Access"),
        ("com.1password.1password", "1Password"),
        ("com.agilebits.onepassword7", "1Password 7"),
        ("com.bitwarden.desktop", "Bitwarden"),
        ("org.keepassxc.keepassxc", "KeePassXC"),
        ("com.dashlane.Dashlane", "Dashlane"),
        ("com.lastpass.LastPass", "LastPass"),
        ("com.nordpass.macos.NordPass", "NordPass"),
        ("me.proton.pass.electron", "Proton Pass"),
        ("com.strongboxsafe.Strongbox", "Strongbox"),
        ("com.enpass.Enpass", "Enpass"),
    ]

    public static var excludedApps: [ExcludedApp] {
        passwordManagers.map { ExcludedApp(bundleId: $0.bundleId, displayName: $0.displayName) }
    }
}
