import AppKit
import PanoStore
import PanoUI
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsController {
    private let prefs: Preferences
    private let store: Store
    private let supportsAutoPaste: Bool
    private let isAccessibilityTrusted: () -> Bool
    private let onOpenAccessibilitySettings: () -> Void
    private let onRevealAppInFinder: () -> Void
    private let hotKeyWarning: () -> String?
    private let onHotKeyChanged: (_ code: UInt32, _ modifiers: UInt32, _ display: String) -> String?
    private let onExclusionsChanged: () -> Void
    private let onOCRChanged: (Bool) -> Void
    private let onMenuBarIconChanged: (Bool) -> Void
    private let onMaskSecretsChanged: (Bool) -> Void
    private let onHighlightChanged: (Bool) -> Void
    private let onThemeChanged: (String) -> Void
    private let onRetentionChanged: () -> Void
    private let onClearLastHour: () -> Void
    private let onClearAllHistory: () -> Void
    private let isCapturePaused: () -> Bool
    private let onToggleCapturePaused: (Bool) -> Void
    private let update: UpdateModel?
    private let navigation = SettingsNavigation()
    private var window: NSWindow?
    private var exclusion: ExclusionModel?

    init(
        prefs: Preferences,
        store: Store,
        update: UpdateModel? = nil,
        supportsAutoPaste: Bool,
        isAccessibilityTrusted: @escaping () -> Bool,
        onOpenAccessibilitySettings: @escaping () -> Void,
        onRevealAppInFinder: @escaping () -> Void,
        hotKeyWarning: @escaping () -> String?,
        onHotKeyChanged: @escaping (_ code: UInt32, _ modifiers: UInt32, _ display: String) -> String?,
        onExclusionsChanged: @escaping () -> Void,
        onOCRChanged: @escaping (Bool) -> Void,
        onMenuBarIconChanged: @escaping (Bool) -> Void,
        onMaskSecretsChanged: @escaping (Bool) -> Void,
        onHighlightChanged: @escaping (Bool) -> Void,
        onThemeChanged: @escaping (String) -> Void,
        onRetentionChanged: @escaping () -> Void,
        onClearLastHour: @escaping () -> Void,
        onClearAllHistory: @escaping () -> Void,
        isCapturePaused: @escaping () -> Bool,
        onToggleCapturePaused: @escaping (Bool) -> Void
    ) {
        self.prefs = prefs
        self.store = store
        self.supportsAutoPaste = supportsAutoPaste
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onRevealAppInFinder = onRevealAppInFinder
        self.hotKeyWarning = hotKeyWarning
        self.onHotKeyChanged = onHotKeyChanged
        self.onExclusionsChanged = onExclusionsChanged
        self.onOCRChanged = onOCRChanged
        self.onMenuBarIconChanged = onMenuBarIconChanged
        self.onMaskSecretsChanged = onMaskSecretsChanged
        self.onHighlightChanged = onHighlightChanged
        self.onThemeChanged = onThemeChanged
        self.onRetentionChanged = onRetentionChanged
        self.onClearLastHour = onClearLastHour
        self.onClearAllHistory = onClearAllHistory
        self.isCapturePaused = isCapturePaused
        self.onToggleCapturePaused = onToggleCapturePaused
        self.update = update
    }

    func show(tab: SettingsTab? = nil) {
        if let tab {
            navigation.selectedTab = tab
        }
        if let window {
            exclusion?.feedbackMessage = nil
            refreshExclusions()
            refreshRunningApps()
            activateWindow(window)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: supportsAutoPaste ? 540 : 470),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = String(localized: "Pano Settings")
        window.center()
        let exclusion = ExclusionModel(
            onAdd: { [weak self] in self?.pickAppToExclude() },
            onAddRunningApp: { [weak self] app in self?.addRunningApp(app) },
            onUpdateKinds: { [weak self] bundleId, kinds in
                self?.updateExcludedKinds(bundleId: bundleId, kinds: kinds)
            },
            onRemove: { [weak self] bundleId in self?.removeExcludedApp(bundleId) },
            onRefreshRunningApps: { [weak self] in self?.refreshRunningApps() }
        )
        self.exclusion = exclusion
        refreshExclusions()
        refreshRunningApps()

        window.contentView = NSHostingView(
            rootView: SettingsView(
                prefs: prefs,
                exclusion: exclusion,
                navigation: navigation,
                update: update,
                supportsAutoPaste: supportsAutoPaste,
                isAccessibilityTrusted: isAccessibilityTrusted,
                onOpenAccessibilitySettings: onOpenAccessibilitySettings,
                onRevealAppInFinder: onRevealAppInFinder,
                onRetentionChanged: { [store, prefs, onRetentionChanged] in
                    Task {
                        await store.setRetention(prefs.retentionRules)
                        _ = try? await store.sweepExpired()
                        await MainActor.run { onRetentionChanged() }
                    }
                },
                onLaunchAtLoginChanged: { Self.setLaunchAtLogin($0) },
                currentLaunchAtLoginStatus: { Self.currentLaunchAtLoginStatus() },
                onOpenLoginItemsSettings: { SMAppService.openSystemSettingsLoginItems() },
                onMenuBarIconChanged: onMenuBarIconChanged,
                hotKeyWarning: hotKeyWarning,
                onHotKeyChanged: onHotKeyChanged,
                onOCRChanged: onOCRChanged,
                onMaskSecretsChanged: onMaskSecretsChanged,
                onHighlightChanged: onHighlightChanged,
                onThemeChanged: onThemeChanged,
                onClearLastHour: onClearLastHour,
                onClearAllHistory: onClearAllHistory,
                isCapturePaused: isCapturePaused,
                onToggleCapturePaused: onToggleCapturePaused
            )
        )
        self.window = window
        activateWindow(window)
    }

    private func activateWindow(_ window: NSWindow) {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak window, prefs] in
            guard window?.isVisible == true, NSApp.isActive else { return }
            ReviewPrompt.promptIfEligible(prefs: prefs)
        }
    }

    private func refreshExclusions() {
        Task { @MainActor in
            let apps = (try? await store.excludedApps()) ?? []
            exclusion?.apps = apps
        }
    }

    private func refreshRunningApps() {
        let selfBundleId = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .compactMap { app -> ExclusionModel.RunningApp? in
                guard let bundleId = app.bundleIdentifier, bundleId != selfBundleId else { return nil }
                guard seen.insert(bundleId).inserted else { return nil }
                let name = app.localizedName ?? bundleId
                return ExclusionModel.RunningApp(bundleId: bundleId, displayName: name)
            }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        exclusion?.runningApps = apps
    }

    private func addRunningApp(_ app: ExclusionModel.RunningApp) {
        Task { @MainActor in
            let existing = (try? await store.excludedBundleIds()) ?? []
            if existing.contains(app.bundleId) {
                exclusion?.feedbackMessage = String(localized: "\(app.displayName) is already excluded.")
                return
            }
            try? await store.addExcludedApp(bundleId: app.bundleId, displayName: app.displayName)
            exclusion?.feedbackMessage = nil
            refreshExclusions()
            onExclusionsChanged()
        }
    }

    private func pickAppToExclude() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Exclude")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task { @MainActor in
            var existing = (try? await store.excludedBundleIds()) ?? []
            var addedCount = 0
            var duplicateNames: [String] = []
            var invalidCount = 0

            for url in urls {
                guard let bundle = Bundle(url: url), let bundleId = bundle.bundleIdentifier else {
                    invalidCount += 1
                    continue
                }
                let name = FileManager.default.displayName(atPath: url.path)
                if existing.contains(bundleId) {
                    duplicateNames.append(name)
                    continue
                }
                try? await store.addExcludedApp(bundleId: bundleId, displayName: name)
                existing.insert(bundleId)
                addedCount += 1
            }

            if addedCount > 0 {
                refreshExclusions()
                onExclusionsChanged()
            }
            exclusion?.feedbackMessage = Self.selectionFeedback(
                addedCount: addedCount, duplicateNames: duplicateNames, invalidCount: invalidCount
            )
        }
    }

    private func updateExcludedKinds(bundleId: String, kinds: Set<Clip.Kind>?) {
        Task { @MainActor in
            try? await store.updateExcludedKinds(bundleId: bundleId, excludedKinds: kinds)
            exclusion?.feedbackMessage = nil
            refreshExclusions()
            onExclusionsChanged()
        }
    }

    private func removeExcludedApp(_ bundleId: String) {
        Task { @MainActor in
            try? await store.removeExcludedApp(bundleId: bundleId)
            exclusion?.feedbackMessage = nil
            refreshExclusions()
            onExclusionsChanged()
        }
    }

    private static func selectionFeedback(
        addedCount: Int, duplicateNames: [String], invalidCount: Int
    ) -> String? {
        guard !duplicateNames.isEmpty || invalidCount > 0 else { return nil }
        var parts: [String] = []
        if duplicateNames.count == 1, let name = duplicateNames.first {
            parts.append(String(localized: "\(name) is already excluded."))
        } else if duplicateNames.count > 1 {
            parts.append(String(localized: "\(duplicateNames.count) apps were already excluded."))
        }
        if invalidCount == 1 {
            parts.append(String(localized: "1 item could not be excluded (missing bundle identifier)."))
        } else if invalidCount > 1 {
            parts.append(String(localized: "\(invalidCount) items could not be excluded (missing bundle identifier)."))
        }
        if addedCount > 0 {
            let added =
                addedCount == 1
                ? String(localized: "Added 1 app.")
                : String(localized: "Added \(addedCount) apps.")
            parts.insert(added, at: 0)
        }
        return parts.joined(separator: " ")
    }

    private static func currentLaunchAtLoginStatus() -> LaunchAtLoginResult {
        switch SMAppService.mainApp.status {
        case .enabled:
            return LaunchAtLoginResult(isEnabled: true)
        case .requiresApproval:
            return LaunchAtLoginResult(
                isEnabled: false,
                message: String(
                    localized:
                        "Allow Pano in System Settings → General → Login Items & Extensions to launch at login."
                ),
                requiresApproval: true
            )
        case .notRegistered, .notFound:
            return LaunchAtLoginResult(isEnabled: false)
        @unknown default:
            return LaunchAtLoginResult(isEnabled: false)
        }
    }

    private static func setLaunchAtLogin(_ enabled: Bool) -> LaunchAtLoginResult {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            NSLog("Pano: launch-at-login \(enabled ? "register" : "unregister") failed: \(error)")
            let status = service.status
            if status == .requiresApproval {
                return LaunchAtLoginResult(
                    isEnabled: false,
                    message: String(
                        localized:
                            "Allow Pano in System Settings → General → Login Items & Extensions to launch at login."
                    ),
                    requiresApproval: true
                )
            }
            return LaunchAtLoginResult(
                isEnabled: status == .enabled,
                message: String(
                    localized:
                        "macOS could not update Login Items. Check System Settings → General → Login Items & Extensions."
                ),
                requiresApproval: false
            )
        }

        let current = currentLaunchAtLoginStatus()
        if enabled, !current.isEnabled, current.message == nil {
            return LaunchAtLoginResult(
                isEnabled: false,
                message: String(
                    localized:
                        "macOS could not enable Launch at Login. Check System Settings → General → Login Items & Extensions."
                ),
                requiresApproval: false
            )
        }
        return current
    }
}
