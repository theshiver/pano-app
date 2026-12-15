import AppKit
import PanoUI
import SwiftUI

@MainActor
final class StoreErrorController {
    private let model: StoreErrorModel
    private let onRetry: () -> Void
    private let onRevealFolder: () -> Void
    private let onBackupAndReset: () -> Void
    private let onQuit: () -> Void
    private var window: NSWindow?

    init(
        errorMessage: String,
        storeFolderPath: String,
        onRetry: @escaping () -> Void,
        onRevealFolder: @escaping () -> Void,
        onBackupAndReset: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.model = StoreErrorModel(errorMessage: errorMessage, storeFolderPath: storeFolderPath)
        self.onRetry = onRetry
        self.onRevealFolder = onRevealFolder
        self.onBackupAndReset = onBackupAndReset
        self.onQuit = onQuit
    }

    func show() {
        if let window {
            activate(window)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: StoreErrorView.width, height: 420),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = PanoL10n.string("storeError.windowTitle")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true

        let hosting = NSHostingView(
            rootView: StoreErrorView(
                model: model,
                onRetry: onRetry,
                onRevealFolder: onRevealFolder,
                onBackupAndReset: onBackupAndReset,
                onQuit: onQuit
            )
        )
        hosting.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
        window.center()
        self.window = window
        activate(window)
    }

    func updateError(_ message: String) {
        model.updateError(message)
        if let window, let hosting = window.contentView {
            window.setContentSize(hosting.fittingSize)
        }
    }

    func updateStatus(_ message: String) {
        model.updateStatus(message)
        if let window, let hosting = window.contentView {
            window.setContentSize(hosting.fittingSize)
        }
    }

    func close() {
        window?.close()
        window = nil
    }

    private func activate(_ window: NSWindow) {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }
}
