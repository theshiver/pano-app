import Foundation

/// Pure state helpers for onboarding presentation, completion persistence, and distribution-specific
/// privacy copy. Keeping these in `PanoUI` allows unit tests to verify first-run behaviour directly.
@MainActor
public enum OnboardingState {
    /// Returns whether onboarding should be shown on launch without marking it as completed.
    public static func shouldShow(prefs: Preferences, force: Bool = false) -> Bool {
        force || !prefs.hasSeenOnboarding
    }

    /// Persists `hasSeenOnboarding = true` only when the user explicitly completes onboarding.
    public static func complete(
        prefs: Preferences,
        loadSamples: Bool,
        enableAutoPaste: Bool,
        checkForUpdates: Bool = true,
        onComplete: (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    ) {
        prefs.hasSeenOnboarding = true
        onComplete(loadSamples, enableAutoPaste, checkForUpdates)
    }

    /// Footer copy tailored to the build's network behaviour (Mac App Store vs Direct DMG).
    public static func privacyFooter(isDirectDistribution: Bool) -> String {
        if isDirectDistribution {
            return String(
                localized:
                    "Free and open source (MIT). Clipboard data stays on this Mac; only optional update checks contact GitHub.",
                bundle: .module
            )
        }
        return String(
            localized: "Free and open source (MIT). Zero telemetry, zero network access.",
            bundle: .module
        )
    }
}
