import Foundation
import Testing

@testable import PanoUI

@MainActor
private func isolatedPreferences() -> (Preferences, UserDefaults, String) {
    let suite = "com.cancetin.pano.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite) ?? .standard
    defaults.removePersistentDomain(forName: suite)
    return (Preferences(defaults: defaults), defaults, suite)
}

@Test func hotKeyRegistrationStatusMapsOSStatusValues() {
    let ok = HotKeyRegistrationStatus.from(handlerStatus: 0, hotKeyStatus: 0, shortcut: "⌘⇧V")
    #expect(ok == .registered)
    #expect(ok.isRegistered)
    #expect(!ok.isConflict)
    #expect(ok.menuWarningTitle == nil)
    #expect(ok.statusMessage(for: "⌘⇧V").contains("⌘⇧V"))

    let conflict = HotKeyRegistrationStatus.from(
        handlerStatus: 0,
        hotKeyStatus: HotKeyRegistrationStatus.conflictOSStatus,
        shortcut: "⌘⇧V"
    )
    #expect(conflict == .conflict(shortcut: "⌘⇧V"))
    #expect(!conflict.isRegistered)
    #expect(conflict.isConflict)
    #expect(conflict.statusMessage(for: "⌘⇧V").contains("⌘⇧V"))
    #expect(conflict.menuWarningTitle?.contains("⌘⇧V") == true)

    let handlerFailure = HotKeyRegistrationStatus.from(handlerStatus: -50, hotKeyStatus: 0, shortcut: "⌘⇧V")
    #expect(handlerFailure == .failed(osStatus: -50))
    #expect(!handlerFailure.isRegistered)
    #expect(!handlerFailure.isConflict)
    #expect(handlerFailure.statusMessage(for: "⌘⇧V").contains("-50"))
    #expect(handlerFailure.menuWarningTitle != nil)

    let hotKeyFailure = HotKeyRegistrationStatus.from(handlerStatus: 0, hotKeyStatus: -9876, shortcut: "⌥⌘V")
    #expect(hotKeyFailure == .failed(osStatus: -9876))
    #expect(!hotKeyFailure.isRegistered)
    #expect(!hotKeyFailure.isConflict)
    #expect(hotKeyFailure.statusMessage(for: "⌥⌘V").contains("-9876"))
}

@MainActor
@Test func hotKeyStatusModelClearsConflictWhenReRegistered() {
    let model = HotKeyStatusModel(status: .conflict(shortcut: "⌘⇧V"))
    #expect(model.status.isConflict)

    model.status = .registered
    #expect(model.status.isRegistered)
    #expect(model.status.menuWarningTitle == nil)
}

@MainActor
@Test func onboardingPersistsCompletionOnlyOnExplicitComplete() {
    let (prefs, defaults, suite) = isolatedPreferences()
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(!prefs.hasSeenOnboarding)
    #expect(OnboardingState.shouldShow(prefs: prefs))
    // Closing the window early must leave hasSeenOnboarding == false.
    #expect(!prefs.hasSeenOnboarding)
    #expect(OnboardingState.shouldShow(prefs: prefs))

    var receivedSamples = false
    var receivedAutoPaste = true
    var receivedCheckForUpdates = true
    OnboardingState.complete(
        prefs: prefs,
        loadSamples: true,
        enableAutoPaste: false,
        checkForUpdates: false
    ) { loadSamples, enableAutoPaste, checkForUpdates in
        receivedSamples = loadSamples
        receivedAutoPaste = enableAutoPaste
        receivedCheckForUpdates = checkForUpdates
    }

    #expect(prefs.hasSeenOnboarding)
    #expect(receivedSamples)
    #expect(!receivedAutoPaste)
    #expect(!receivedCheckForUpdates)
    #expect(!OnboardingState.shouldShow(prefs: prefs))
    #expect(OnboardingState.shouldShow(prefs: prefs, force: true))
}

@MainActor
@Test func onboardingPrivacyFooterDistinguishesMASAndDirectBuilds() {
    let masCopy = OnboardingState.privacyFooter(isDirectDistribution: false)
    let directCopy = OnboardingState.privacyFooter(isDirectDistribution: true)

    #expect(masCopy != directCopy)
    #expect(masCopy.localizedCaseInsensitiveContains("zero network"))
    #expect(!masCopy.localizedCaseInsensitiveContains("GitHub"))
    #expect(directCopy.localizedCaseInsensitiveContains("GitHub"))
    #expect(!directCopy.localizedCaseInsensitiveContains("zero network"))
}
