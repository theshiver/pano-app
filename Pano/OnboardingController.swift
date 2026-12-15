import AppKit
import PanoUI
import SwiftUI

@MainActor
final class OnboardingController {
    private let prefs: Preferences
    private let hotKeyStatus: HotKeyStatusModel
    private let supportsAutoPaste: Bool
    private let isDirectDistribution: Bool
    private let onHotKeyChanged: () -> Void
    private let onLaunchAtLoginChanged: (Bool) -> Void
    private let onComplete: (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    private var window: NSWindow?

    init(
        prefs: Preferences,
        hotKeyStatus: HotKeyStatusModel,
        supportsAutoPaste: Bool,
        isDirectDistribution: Bool,
        onHotKeyChanged: @escaping () -> Void,
        onLaunchAtLoginChanged: @escaping (Bool) -> Void,
        onComplete: @escaping (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    ) {
        self.prefs = prefs
        self.hotKeyStatus = hotKeyStatus
        self.supportsAutoPaste = supportsAutoPaste
        self.isDirectDistribution = isDirectDistribution
        self.onHotKeyChanged = onHotKeyChanged
        self.onLaunchAtLoginChanged = onLaunchAtLoginChanged
        self.onComplete = onComplete
    }

    static var isOnboardingForced: Bool {
        #if DEBUG
            return ProcessInfo.processInfo.environment["PANO_FORCE_ONBOARDING"] == "1"
        #else
            return false
        #endif
    }

    @discardableResult
    func showIfNeeded() -> Bool {
        guard OnboardingState.shouldShow(prefs: prefs, force: Self.isOnboardingForced) else {
            return false
        }
        show()
        return true
    }

    func show() {
        let window =
            self.window
            ?? NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: OnboardingView.width, height: 520),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        let hosting = NSHostingView(
            rootView: OnboardingView(
                prefs: prefs,
                hotKeyStatus: hotKeyStatus,
                supportsAutoPaste: supportsAutoPaste,
                isDirectDistribution: isDirectDistribution,
                automaticallyChecksForUpdates: prefs.automaticallyChecksForUpdates,
                onHotKeyChanged: onHotKeyChanged,
                onLaunchAtLoginChanged: onLaunchAtLoginChanged
            ) { [weak self] loadSamples, enableAutoPaste, checkForUpdates in
                guard let self else { return }
                OnboardingState.complete(
                    prefs: self.prefs,
                    loadSamples: loadSamples,
                    enableAutoPaste: enableAutoPaste,
                    checkForUpdates: checkForUpdates,
                    onComplete: self.onComplete
                )
                self.close()
            }
        )
        hosting.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
        window.center()
        self.window = window
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func close() {
        window?.close()
        window = nil
    }
}
