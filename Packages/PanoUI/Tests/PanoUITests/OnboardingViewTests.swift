import Foundation
import Testing

@testable import PanoUI

@MainActor
@Test func onboardingFooterDistinguishesDistribution() {
    #expect(
        OnboardingView.footerText(supportsAutoPaste: false)
            == "Free and open source (MIT). Zero telemetry, zero network access."
    )
    #expect(
        OnboardingView.footerText(supportsAutoPaste: true)
            == "Free and open source (MIT). Clipboard data stays local. Optional update checks use GitHub."
    )
}

@MainActor
@Test func automaticUpdatePreferenceDefaultsEnabledAndPersistsDisabled() throws {
    let suiteName = "com.cancetin.pano.tests.onboarding.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let initial = Preferences(defaults: defaults)
    #expect(!initial.hasSeenOnboarding)
    #expect(initial.automaticallyChecksForUpdates)

    initial.hasSeenOnboarding = true
    initial.automaticallyChecksForUpdates = false

    let reloaded = Preferences(defaults: defaults)
    #expect(reloaded.hasSeenOnboarding)
    #expect(!reloaded.automaticallyChecksForUpdates)
}
