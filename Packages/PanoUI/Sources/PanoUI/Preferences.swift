import Carbon.HIToolbox
import Foundation
import PanoStore

public enum PanelPosition: String, CaseIterable, Sendable {
    case nearCursor
    case activeScreenCentre
}

/// User preferences. Stored properties (so `@Observable` can track them and SwiftUI updates when
/// they change from anywhere), loaded from `UserDefaults` at init and written back on each set.
@MainActor
@Observable
public final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults

    public var panelPosition: PanelPosition {
        didSet { defaults.set(panelPosition.rawValue, forKey: Key.panelPosition) }
    }
    public var retentionSecretHours: Int {
        didSet { defaults.set(retentionSecretHours, forKey: Key.retentionSecretHours) }
    }
    public var retentionImageDays: Int { didSet { defaults.set(retentionImageDays, forKey: Key.retentionImageDays) } }
    public var retentionOtherDays: Int { didSet { defaults.set(retentionOtherDays, forKey: Key.retentionOtherDays) } }
    public var launchAtLogin: Bool { didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) } }
    /// Set when the user answers the "press ⌘V" hint with "Don't remind me". Until then the hint
    /// appears after every ⏎, because an ⏎ that visibly does nothing reads as a broken app.
    public var copyHintDismissed: Bool {
        didSet { defaults.set(copyHintDismissed, forKey: Key.copyHintDismissed) }
    }
    /// Marketing version for which the Auto-Paste Accessibility recovery card was dismissed,
    /// so the recovery prompt reappears after each app update when macOS resets trust.
    public var autoPasteRecoveryDismissedVersion: String? {
        didSet { defaults.set(autoPasteRecoveryDismissedVersion, forKey: Key.autoPasteRecoveryDismissedVersion) }
    }
    /// Set once the first-run window has been shown, so it is not shown again on later launches.
    public var hasSeenOnboarding: Bool { didSet { defaults.set(hasSeenOnboarding, forKey: Key.hasSeenOnboarding) } }
    public var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon) } }
    public var ocrEnabled: Bool { didSet { defaults.set(ocrEnabled, forKey: Key.ocrEnabled) } }
    public var maskSecrets: Bool { didSet { defaults.set(maskSecrets, forKey: Key.maskSecrets) } }
    public var highlightCode: Bool { didSet { defaults.set(highlightCode, forKey: Key.highlightCode) } }
    public var renderMarkdown: Bool { didSet { defaults.set(renderMarkdown, forKey: Key.renderMarkdown) } }
    public var syntaxTheme: String { didSet { defaults.set(syntaxTheme, forKey: Key.syntaxTheme) } }
    public var autoPaste: Bool { didSet { defaults.set(autoPaste, forKey: Key.autoPaste) } }
    public var ocrTipDismissed: Bool { didSet { defaults.set(ocrTipDismissed, forKey: Key.ocrTipDismissed) } }
    public var transformTipDismissed: Bool {
        didSet { defaults.set(transformTipDismissed, forKey: Key.transformTipDismissed) }
    }
    public var panelWidth: Double { didSet { defaults.set(panelWidth, forKey: Key.panelWidth) } }
    public var panelHeight: Double { didSet { defaults.set(panelHeight, forKey: Key.panelHeight) } }
    public var firstLaunchDate: Date { didSet { defaults.set(firstLaunchDate, forKey: Key.firstLaunchDate) } }
    public var totalPastes: Int { didSet { defaults.set(totalPastes, forKey: Key.totalPastes) } }
    public var usedPowerFeature: Bool { didSet { defaults.set(usedPowerFeature, forKey: Key.usedPowerFeature) } }
    public var lastReviewPromptVersion: String? {
        didSet { defaults.set(lastReviewPromptVersion, forKey: Key.lastReviewPromptVersion) }
    }
    public var automaticallyChecksForUpdates: Bool {
        didSet { defaults.set(automaticallyChecksForUpdates, forKey: Key.automaticallyChecksForUpdates) }
    }
    public var lastUpdateCheckDate: Date? {
        didSet { defaults.set(lastUpdateCheckDate, forKey: Key.lastUpdateCheckDate) }
    }
    public var dismissedUpdateVersion: String? {
        didSet { defaults.set(dismissedUpdateVersion, forKey: Key.dismissedUpdateVersion) }
    }
    public var updateCheckETag: String? {
        didSet { defaults.set(updateCheckETag, forKey: Key.updateCheckETag) }
    }
    public var cachedReleaseData: Data? {
        didSet { defaults.set(cachedReleaseData, forKey: Key.cachedReleaseData) }
    }

    /// Global hotkey: a virtual key code and Carbon modifier mask, plus a display string like "⌘⇧V".
    public var hotKeyCode: UInt32 { didSet { defaults.set(Int(hotKeyCode), forKey: Key.hotKeyCode) } }
    public var hotKeyModifiers: UInt32 { didSet { defaults.set(Int(hotKeyModifiers), forKey: Key.hotKeyModifiers) } }
    public var hotKeyDisplay: String { didSet { defaults.set(hotKeyDisplay, forKey: Key.hotKeyDisplay) } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        panelPosition = defaults.string(forKey: Key.panelPosition).flatMap(PanelPosition.init) ?? .nearCursor
        retentionSecretHours = defaults.object(forKey: Key.retentionSecretHours) as? Int ?? 1
        retentionImageDays = defaults.object(forKey: Key.retentionImageDays) as? Int ?? 7
        retentionOtherDays = defaults.object(forKey: Key.retentionOtherDays) as? Int ?? 30
        launchAtLogin = defaults.bool(forKey: Key.launchAtLogin)
        copyHintDismissed = defaults.bool(forKey: Key.copyHintDismissed)
        autoPasteRecoveryDismissedVersion = defaults.string(forKey: Key.autoPasteRecoveryDismissedVersion)
        hasSeenOnboarding = defaults.bool(forKey: Key.hasSeenOnboarding)
        showMenuBarIcon = defaults.object(forKey: Key.showMenuBarIcon) as? Bool ?? true
        ocrEnabled = defaults.object(forKey: Key.ocrEnabled) as? Bool ?? true
        maskSecrets = defaults.object(forKey: Key.maskSecrets) as? Bool ?? false
        highlightCode = defaults.object(forKey: Key.highlightCode) as? Bool ?? true
        renderMarkdown = defaults.object(forKey: Key.renderMarkdown) as? Bool ?? true
        syntaxTheme = defaults.string(forKey: Key.syntaxTheme) ?? "atom-one-dark"
        autoPaste = defaults.object(forKey: Key.autoPaste) as? Bool ?? true
        ocrTipDismissed = defaults.bool(forKey: Key.ocrTipDismissed)
        transformTipDismissed = defaults.bool(forKey: Key.transformTipDismissed)
        panelWidth = defaults.object(forKey: Key.panelWidth) as? Double ?? Double(Theme.windowWidth)
        panelHeight = defaults.object(forKey: Key.panelHeight) as? Double ?? Double(Theme.windowHeight)
        if let savedFirstLaunch = defaults.object(forKey: Key.firstLaunchDate) as? Date {
            firstLaunchDate = savedFirstLaunch
        } else {
            let now = Date()
            firstLaunchDate = now
            defaults.set(now, forKey: Key.firstLaunchDate)
        }
        totalPastes = defaults.integer(forKey: Key.totalPastes)
        usedPowerFeature = defaults.bool(forKey: Key.usedPowerFeature)
        lastReviewPromptVersion = defaults.string(forKey: Key.lastReviewPromptVersion)
        automaticallyChecksForUpdates = defaults.object(forKey: Key.automaticallyChecksForUpdates) as? Bool ?? true
        lastUpdateCheckDate = defaults.object(forKey: Key.lastUpdateCheckDate) as? Date
        dismissedUpdateVersion = defaults.string(forKey: Key.dismissedUpdateVersion)
        updateCheckETag = defaults.string(forKey: Key.updateCheckETag)
        cachedReleaseData = defaults.data(forKey: Key.cachedReleaseData)
        hotKeyCode = UInt32(defaults.object(forKey: Key.hotKeyCode) as? Int ?? kVK_ANSI_V)
        hotKeyModifiers = UInt32(defaults.object(forKey: Key.hotKeyModifiers) as? Int ?? (cmdKey | shiftKey))
        hotKeyDisplay = defaults.string(forKey: Key.hotKeyDisplay) ?? "⌘⇧V"
    }

    /// "1.0.0" from the bundle. The build number is deliberately left out: Xcode Cloud assigns it,
    /// so it is always "1" in a local build and means nothing to the person reading it.
    public static var marketingVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    public func isAutoPasteRecoveryDismissed(forVersion version: String = Preferences.marketingVersion) -> Bool {
        autoPasteRecoveryDismissedVersion == version
    }

    public var retentionRules: RetentionRules {
        var rules = RetentionRules()
        rules.secret = TimeInterval(retentionSecretHours) * 3600
        rules.image = TimeInterval(retentionImageDays) * 86_400
        rules.other = TimeInterval(retentionOtherDays) * 86_400
        return rules
    }

    /// A curated set of Highlightr (highlight.js) themes offered in Settings.
    public static let syntaxThemes: [(id: String, label: String)] = [
        ("atom-one-dark", "Atom One Dark"), ("atom-one-light", "Atom One Light"),
        ("github-dark", "GitHub Dark"), ("github", "GitHub Light"),
        ("monokai", "Monokai"), ("dracula", "Dracula"), ("nord", "Nord"),
        ("tokyo-night-dark", "Tokyo Night"), ("xcode-dark", "Xcode Dark"), ("xcode", "Xcode Light"),
        ("solarized-dark", "Solarized Dark"), ("solarized-light", "Solarized Light"),
    ]

    private enum Key {
        static let panelPosition = "panelPosition"
        static let retentionSecretHours = "retentionSecretHours"
        static let retentionImageDays = "retentionImageDays"
        static let retentionOtherDays = "retentionOtherDays"
        static let launchAtLogin = "launchAtLogin"
        static let copyHintDismissed = "copyHintDismissed"
        static let autoPasteRecoveryDismissedVersion = "autoPasteRecoveryDismissedVersion"
        static let hasSeenOnboarding = "hasSeenOnboarding"
        static let ocrEnabled = "ocrEnabled"
        static let maskSecrets = "maskSecrets"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let renderMarkdown = "renderMarkdown"
        static let highlightCode = "highlightCode"
        static let syntaxTheme = "syntaxTheme"
        static let autoPaste = "autoPaste"
        static let ocrTipDismissed = "ocrTipDismissed"
        static let transformTipDismissed = "transformTipDismissed"
        static let panelWidth = "panelWidth"
        static let panelHeight = "panelHeight"
        static let firstLaunchDate = "firstLaunchDate"
        static let totalPastes = "totalPastes"
        static let usedPowerFeature = "usedPowerFeature"
        static let lastReviewPromptVersion = "lastReviewPromptVersion"
        static let automaticallyChecksForUpdates = "automaticallyChecksForUpdates"
        static let lastUpdateCheckDate = "lastUpdateCheckDate"
        static let dismissedUpdateVersion = "dismissedUpdateVersion"
        static let updateCheckETag = "updateCheckETag"
        static let cachedReleaseData = "cachedReleaseData"
        static let hotKeyCode = "hotKeyCode"
        static let hotKeyModifiers = "hotKeyModifiers"
        static let hotKeyDisplay = "hotKeyDisplay"
    }
}
