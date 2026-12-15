import AppKit
import PanoUI
import SwiftUI

@MainActor
final class OnboardingController {
    private let prefs: Preferences
    private let supportsAutoPaste: Bool
    private let isAccessibilityTrusted: () -> Bool
    private let onRequestAccessibility: () -> Void
    private let onOpenAccessibilitySettings: () -> Void
    private let onRevealAppInFinder: () -> Void
    private let onDismiss: () -> Void
    private let onComplete: (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    private var window: NSWindow?

    init(
        prefs: Preferences,
        supportsAutoPaste: Bool,
        isAccessibilityTrusted: @escaping () -> Bool = { false },
        onRequestAccessibility: @escaping () -> Void = {},
        onOpenAccessibilitySettings: @escaping () -> Void = {},
        onRevealAppInFinder: @escaping () -> Void = {},
        onDismiss: @escaping () -> Void = {},
        onComplete: @escaping (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    ) {
        self.prefs = prefs
        self.supportsAutoPaste = supportsAutoPaste
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onRequestAccessibility = onRequestAccessibility
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onRevealAppInFinder = onRevealAppInFinder
        self.onDismiss = onDismiss
        self.onComplete = onComplete
    }

    private var forceOnboarding: Bool {
        #if DEBUG
            return ProcessInfo.processInfo.environment["PANO_FORCE_ONBOARDING"] == "1"
        #else
            return false
        #endif
    }

    @discardableResult
    func showIfNeeded() -> Bool {
        if forceOnboarding {
            show()
            return true
        }
        guard !prefs.hasSeenOnboarding else { return false }
        prefs.hasSeenOnboarding = true
        show()
        return true
    }

    func show() {
        let window =
            self.window
            ?? NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: OnboardingView.width, height: 460),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        let hosting = NSHostingView(
            rootView: OnboardingView(
                hotKeyDisplay: prefs.hotKeyDisplay,
                supportsAutoPaste: supportsAutoPaste,
                automaticallyChecksForUpdates: prefs.automaticallyChecksForUpdates,
                isAccessibilityTrusted: isAccessibilityTrusted,
                onRequestAccessibility: onRequestAccessibility,
                onOpenAccessibilitySettings: onOpenAccessibilitySettings,
                onRevealAppInFinder: onRevealAppInFinder,
                onDismiss: onDismiss
            ) { [weak self] loadSamples, enableAutoPaste, checkForUpdates in
                self?.onComplete(loadSamples, enableAutoPaste, checkForUpdates)
                self?.close()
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
