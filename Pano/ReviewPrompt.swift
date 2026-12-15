import AppKit
import PanoUI
import StoreKit

@MainActor
enum ReviewPrompt {
    static let appStoreReviewURL = URL(string: "https://apps.apple.com/app/id6812981549?action=write-review")

    static func recordCopy(prefs: Preferences) {
        prefs.totalPastes += 1
    }

    static func isEligible(prefs: Preferences) -> Bool {
        #if !DIRECT_DISTRIBUTION
            let version = Preferences.marketingVersion
            guard prefs.lastReviewPromptVersion != version else { return false }
            let days = Date().timeIntervalSince(prefs.firstLaunchDate) / 86_400
            guard days >= 3 else { return false }
            return prefs.totalPastes >= 15 || (prefs.totalPastes >= 8 && prefs.usedPowerFeature)
        #else
            return false
        #endif
    }

    static func promptIfEligible(prefs: Preferences, in viewController: NSViewController) {
        #if !DIRECT_DISTRIBUTION
            guard isEligible(prefs: prefs) else { return }
            prefs.lastReviewPromptVersion = Preferences.marketingVersion
            NSApp.activate()
            AppStore.requestReview(in: viewController)
        #endif
    }
}
