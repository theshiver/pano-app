import AppKit
import Carbon.HIToolbox
import PanoCore
import PanoStore
import PanoUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: Store?
    private var engine: CaptureEngine?
    private var panel: PanelController?
    private var model: PanelModel?
    private var hotKey: GlobalHotKey?
    private var statusItem: NSStatusItem?
    private var onboarding: OnboardingController?
    private var pasteHint: PasteHintController?
    private var settings: SettingsController?
    private var storeError: StoreErrorController?
    private var prefs: Preferences?
    private var sweepTask: Task<Void, Never>?
    private var isPaused = false

    #if DIRECT_DISTRIBUTION
        private var updateService: UpdateService?
        private let supportsAutoPaste = true
    #else
        private let supportsAutoPaste = false
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        openStoreOrShowRecovery()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasPendingDelete else { return .terminateNow }
        Task { @MainActor in
            await model.flushPendingDelete()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func openStoreOrShowRecovery() {
        let folder = Self.storeFolder()
        do {
            let store = try Store(folder: folder)
            finishLaunching(with: store)
        } catch {
            NSLog("Pano: failed to open store: \(error)")
            presentStoreRecovery(error: error, folder: folder)
        }
    }

    private func presentStoreRecovery(error: any Error, folder: URL) {
        setUpErrorStatusItem()
        let controller = StoreErrorController(
            errorMessage: error.localizedDescription,
            storeFolderPath: folder.path,
            onRetry: { [weak self] in self?.retryOpenStore() },
            onRevealFolder: { [weak self] in self?.revealStoreFolder() },
            onBackupAndReset: { [weak self] in self?.backupAndResetStore() },
            onQuit: { NSApp.terminate(nil) }
        )
        self.storeError = controller
        controller.show()
    }

    private func retryOpenStore() {
        let folder = Self.storeFolder()
        do {
            let store = try Store(folder: folder)
            completeRecovery(with: store, recoveredFromBackup: false)
        } catch {
            NSLog("Pano: retry open store failed: \(error)")
            storeError?.updateError(error.localizedDescription)
        }
    }

    private func backupAndResetStore() {
        let folder = Self.storeFolder()
        do {
            _ = try StoreRecovery.backupCorruptedStore(in: folder)
            let store = try Store(folder: folder)
            completeRecovery(with: store, recoveredFromBackup: true)
        } catch {
            NSLog("Pano: backup and reset failed: \(error)")
            storeError?.updateStatus(PanoL10n.backupFailedMessage(error.localizedDescription))
        }
    }

    private func completeRecovery(with store: Store, recoveredFromBackup: Bool) {
        storeError?.close()
        storeError = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        finishLaunching(with: store)
        if recoveredFromBackup {
            model?.showStatusMessage(PanoL10n.string("storeError.recoveredStatus"))
        }
    }

    @objc private func showRecoveryWindow() {
        storeError?.show()
    }

    @objc private func revealStoreFolder() {
        let folder = Self.storeFolder()
        if FileManager.default.fileExists(atPath: folder.path) {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } else {
            NSWorkspace.shared.open(folder.deletingLastPathComponent())
        }
    }

    private func setUpErrorStatusItem() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = NSImage(named: "MenuBarIcon")
            item.button?.image?.accessibilityDescription = PanoL10n.string("storeError.menu.tooltip")
            statusItem = item
        }
        statusItem?.button?.appearsDisabled = true
        statusItem?.button?.toolTip = PanoL10n.string("storeError.menu.tooltip")
        statusItem?.menu = buildErrorMenu()
    }

    private func buildErrorMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(
            withTitle: PanoL10n.string("storeError.menu.showRecovery"),
            action: #selector(showRecoveryWindow),
            keyEquivalent: ""
        ).target = self
        menu.addItem(
            withTitle: PanoL10n.string("storeError.menu.revealFolder"),
            action: #selector(revealStoreFolder),
            keyEquivalent: ""
        ).target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: PanoL10n.string("storeError.menu.quit"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        return menu
    }

    private func finishLaunching(with store: Store) {
        self.store = store
        #if DEBUG
            if ProcessInfo.processInfo.environment["PANO_SEED"] == "1" { Task { try? await DemoSeed.run(store) } }
        #endif

        let prefs = Preferences()
        self.prefs = prefs
        Task {
            await store.setRetention(prefs.retentionRules)
            _ = try? await store.sweepExpired()
        }
        startRetentionSweepLoop(store: store)

        let engine = CaptureEngine(store: store)
        self.engine = engine
        Task { [weak self] in
            await engine.setExclusions((try? await store.excludedApps()) ?? [])
            await engine.setOCREnabled(prefs.ocrEnabled)
            await engine.setMaskSecrets(prefs.maskSecrets)
            await engine.setOnChange { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.panel?.isVisible == true else { return }
                    self.model?.reload(scope: .all)
                }
            }
            await engine.start()
        }

        let panel = PanelController(prefs: prefs)
        self.panel = panel

        let hint = PasteHintController(prefs: prefs)
        self.pasteHint = hint
        hint.showForDebugIfRequested()

        let actions = PanelActions(
            paste: { [weak self, weak panel] id, plainText in
                Task { @MainActor in
                    panel?.hide(animated: false)
                    let payload: [(uti: String, data: Data)]
                    if plainText, let plain = try? await store.firstPayload(of: id, uti: "public.utf8-plain-text") {
                        payload = [plain]
                    } else {
                        payload = (try? await store.payload(of: id)) ?? []
                    }
                    await self?.deliverPaste(payload: payload, prefs: prefs, hint: hint)
                }
            },
            pasteText: { [weak self, weak panel] text, html in
                Task { @MainActor in
                    panel?.hide(animated: false)
                    var payload = [("public.utf8-plain-text", Data(text.utf8))]
                    if let html { payload.insert(("public.html", Data(html.utf8)), at: 0) }
                    await self?.deliverPaste(payload: payload, prefs: prefs, hint: hint)
                }
            },
            close: { [weak panel] in
                Task { @MainActor in panel?.hide() }
            },
            openSettings: { [weak self] in
                Task { @MainActor in self?.openSettings() }
            },
            openUpdates: { [weak self] in
                Task { @MainActor in self?.openUpdates() }
            }
        )
        #if DIRECT_DISTRIBUTION
            let updateService = UpdateService(prefs: prefs) { [weak self] in
                self?.refreshStatusItem()
            }
            self.updateService = updateService
            let currentUpdateModel: UpdateModel? = updateService.model
        #else
            let currentUpdateModel: UpdateModel? = nil
        #endif

        let model = PanelModel(store: store, actions: actions)
        model.prefs = prefs
        model.update = currentUpdateModel
        model.supportsAutoPaste = supportsAutoPaste
        model.searchDebounce = .milliseconds(35)
        #if DIRECT_DISTRIBUTION
            model.isAccessibilityTrusted = { AutoPasteService.isTrusted }
        #endif
        model.onOCRChanged = { [weak self] enabled in Task { await self?.engine?.setOCREnabled(enabled) } }
        self.model = model
        panel.setContent(PanelView(model: model), model: model)

        installHotKey()
        setUpStatusItem(visible: prefs.showMenuBarIcon)

        Task { @MainActor in RichPreview.prewarm() }

        let onboarding = OnboardingController(prefs: prefs, supportsAutoPaste: supportsAutoPaste) {
            [weak self] loadSamples, enableAutoPaste, checkForUpdates in
            #if DIRECT_DISTRIBUTION
                prefs.autoPaste = enableAutoPaste
                self?.updateService?.setAutomaticChecks(checkForUpdates)
            #endif
            if loadSamples {
                Task {
                    await StarterSeed.seedIfEmpty(store)
                    await MainActor.run { self?.model?.reload(selectTop: true, scope: .all) }
                }
            }
        }
        self.onboarding = onboarding
        #if DIRECT_DISTRIBUTION
            let showedOnboarding = onboarding.showIfNeeded()
        #else
            onboarding.showIfNeeded()
        #endif

        #if DIRECT_DISTRIBUTION
            let isTrusted = { AutoPasteService.isTrusted }
            let openAccessibility = { AutoPasteService.openSettingsPane() }
            let revealApp = { AutoPasteService.revealAppInFinder() }
        #else
            let isTrusted = { false }
            let openAccessibility = {}
            let revealApp = {}
        #endif

        settings = SettingsController(
            prefs: prefs,
            store: store,
            update: currentUpdateModel,
            supportsAutoPaste: supportsAutoPaste,
            isAccessibilityTrusted: isTrusted,
            onOpenAccessibilitySettings: openAccessibility,
            onRevealAppInFinder: revealApp,
            onHotKeyChanged: { [weak self] in
                self?.installHotKey()
                self?.refreshStatusItem()
            },
            onExclusionsChanged: { [weak self] in self?.reloadExclusions() },
            onOCRChanged: { [weak self] enabled in
                Task { await self?.engine?.setOCREnabled(enabled) }
            },
            onMenuBarIconChanged: { [weak self] show in
                self?.setUpStatusItem(visible: show)
            },
            onMaskSecretsChanged: { [weak self] enabled in
                Task { await self?.engine?.setMaskSecrets(enabled) }
            },
            onHighlightChanged: { [weak self] _ in self?.model?.reload(scope: .items) },
            onThemeChanged: { [weak self] _ in self?.model?.reload(scope: .items) },
            onRetentionChanged: { [weak self] in self?.model?.reload(scope: .all) },
            onClearLastHour: { [weak self] in self?.clearRecent(seconds: 3600) },
            onClearAllHistory: { [weak self] in self?.clearHistory() },
            isCapturePaused: { [weak self] in self?.isPaused ?? false },
            onToggleCapturePaused: { [weak self] paused in self?.setCapturePaused(paused) }
        )

        #if DIRECT_DISTRIBUTION
            if !showedOnboarding {
                updateService.startIfEnabled()
            }
        #endif
    }

    private func deliverPaste(payload: [(uti: String, data: Data)], prefs: Preferences, hint: PasteHintController) async
    {
        PasteService.write(payload)
        ReviewPrompt.recordCopy(prefs: prefs)
        #if DIRECT_DISTRIBUTION
            let pasted = await AutoPasteService.pasteAfterHide(auto: prefs.autoPaste)
            if !pasted { hint.showIfNeeded() }
        #else
            hint.showIfNeeded()
        #endif
    }

    private func startRetentionSweepLoop(store: Store) {
        sweepTask?.cancel()
        sweepTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard !Task.isCancelled else { return }
                let removed = (try? await store.sweepExpired()) ?? 0
                // SQLite can reuse the id of a removed clip, so cached previews must go with it.
                if removed > 0 { await MainActor.run { PreviewCache.shared.clearAll() } }
            }
        }
    }

    private func reloadExclusions() {
        guard let store, let engine else { return }
        Task { await engine.setExclusions((try? await store.excludedApps()) ?? []) }
    }

    private func installHotKey() {
        guard let prefs else { return }
        hotKey = GlobalHotKey(keyCode: prefs.hotKeyCode, modifiers: prefs.hotKeyModifiers) { [weak self] in
            Task { @MainActor in self?.toggle() }
        }
    }

    // MARK: Menu bar

    private func setUpStatusItem(visible: Bool) {
        guard visible else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(named: "MenuBarIcon")
        item.button?.image?.accessibilityDescription = "Pano"
        statusItem = item
        refreshStatusItem()
    }

    private func refreshStatusItem() {
        statusItem?.button?.appearsDisabled = isPaused
        statusItem?.button?.toolTip = isPaused ? String(localized: "Pano — paused") : "Pano"
        statusItem?.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let open = menu.addItem(
            withTitle: String(localized: "Open Pano"), action: #selector(openPanel), keyEquivalent: ""
        )
        open.target = self
        if let prefs {
            let eq = Self.menuKeyEquivalent(for: prefs.hotKeyCode)
            open.keyEquivalent = eq
            open.keyEquivalentModifierMask = Self.cocoaModifiers(from: prefs.hotKeyModifiers)
        }

        let pause = menu.addItem(
            withTitle: String(localized: "Pause capture"), action: #selector(togglePause), keyEquivalent: ""
        )
        pause.target = self
        pause.state = isPaused ? .on : .off

        menu.addItem(.separator())
        let clearMenu = NSMenu()
        clearMenu.addItem(
            withTitle: String(localized: "Last 15 Minutes"), action: #selector(clearLast15Minutes), keyEquivalent: ""
        ).target = self
        clearMenu.addItem(
            withTitle: String(localized: "Last Hour"), action: #selector(clearLastHour), keyEquivalent: ""
        ).target = self
        clearMenu.addItem(.separator())
        clearMenu.addItem(
            withTitle: String(localized: "All Unpinned…"), action: #selector(clearHistory), keyEquivalent: ""
        ).target = self
        let clearRoot = NSMenuItem(title: String(localized: "Clear History"), action: nil, keyEquivalent: "")
        clearRoot.submenu = clearMenu
        menu.addItem(clearRoot)

        #if DIRECT_DISTRIBUTION
            let updateTitle: String
            if let release = updateService?.model.availableRelease {
                updateTitle = String(localized: "Update Available (v\(release.version))…")
            } else {
                updateTitle = String(localized: "Check for Updates…")
            }
            menu.addItem(withTitle: updateTitle, action: #selector(checkForUpdates), keyEquivalent: "")
                .target = self
        #else
            menu.addItem(
                withTitle: String(localized: "Rate on App Store…"), action: #selector(rateOnAppStore),
                keyEquivalent: ""
            )
            .target = self
        #endif

        menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
            .target = self

        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit Pano"), action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        return menu
    }

    private static func cocoaModifiers(from carbon: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbon & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if carbon & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbon & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbon & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    private static func menuKeyEquivalent(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "a"
        case kVK_ANSI_B: return "b"
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_D: return "d"
        case kVK_ANSI_E: return "e"
        case kVK_ANSI_F: return "f"
        case kVK_ANSI_G: return "g"
        case kVK_ANSI_H: return "h"
        case kVK_ANSI_I: return "i"
        case kVK_ANSI_J: return "j"
        case kVK_ANSI_K: return "k"
        case kVK_ANSI_L: return "l"
        case kVK_ANSI_M: return "m"
        case kVK_ANSI_N: return "n"
        case kVK_ANSI_O: return "o"
        case kVK_ANSI_P: return "p"
        case kVK_ANSI_Q: return "q"
        case kVK_ANSI_R: return "r"
        case kVK_ANSI_S: return "s"
        case kVK_ANSI_T: return "t"
        case kVK_ANSI_U: return "u"
        case kVK_ANSI_V: return "v"
        case kVK_ANSI_W: return "w"
        case kVK_ANSI_X: return "x"
        case kVK_ANSI_Y: return "y"
        case kVK_ANSI_Z: return "z"
        case kVK_Space: return " "
        default: return ""
        }
    }

    @objc private func openPanel() {
        guard let panel, !panel.isVisible else { return }
        toggle()
    }

    @objc private func openSettings() {
        settings?.show()
    }

    private func openUpdates() {
        settings?.show(tab: .about)
    }

    #if DIRECT_DISTRIBUTION
        @objc private func checkForUpdates() {
            settings?.show(tab: .about)
            if updateService?.model.availableRelease == nil, updateService?.model.isBusy == false {
                updateService?.check(userInitiated: true)
            }
        }
    #else
        @objc private func rateOnAppStore() {
            guard let url = ReviewPrompt.appStoreReviewURL else { return }
            NSWorkspace.shared.open(url)
        }
    #endif

    @objc private func togglePause() {
        setCapturePaused(!isPaused)
    }

    private func setCapturePaused(_ paused: Bool) {
        isPaused = paused
        Task { await engine?.setPaused(paused) }
        refreshStatusItem()
    }

    @objc private func clearLast15Minutes() {
        clearRecent(seconds: 900)
    }

    @objc private func clearLastHour() {
        clearRecent(seconds: 3600)
    }

    private func clearRecent(seconds: TimeInterval) {
        guard let store else { return }
        let cutoff = Date().addingTimeInterval(-seconds)
        Task { @MainActor in
            await model?.flushPendingDelete()
            let count = (try? await store.countRecentUnpinned(since: cutoff)) ?? 0
            guard count > 0 else {
                let emptyAlert = NSAlert()
                emptyAlert.messageText = PanoL10n.string("alert.clearRecent.empty.title")
                emptyAlert.informativeText = PanoL10n.string("alert.clearRecent.empty.message")
                emptyAlert.alertStyle = .informational
                emptyAlert.addButton(withTitle: PanoL10n.string("action.ok"))
                NSApp.activate()
                _ = emptyAlert.runModal()
                return
            }
            let alert = NSAlert()
            alert.messageText = PanoL10n.clearRecentTitle(seconds: seconds)
            alert.informativeText = PanoL10n.clearRecentMessage(count: count)
            alert.alertStyle = .warning
            alert.addButton(withTitle: PanoL10n.string("action.clear"))
            alert.addButton(withTitle: PanoL10n.string("action.cancel"))
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let deleted = (try? await store.clearHistory(since: cutoff)) ?? 0
            PreviewCache.shared.clearAll()
            model?.reload(scope: .all)
            reportClearedCount(deleted)
        }
    }

    @objc private func clearHistory() {
        guard let store else { return }
        let alert = NSAlert()
        alert.messageText = PanoL10n.string("alert.clearAll.title")
        alert.informativeText = PanoL10n.string("alert.clearAll.message")
        alert.alertStyle = .warning
        alert.addButton(withTitle: PanoL10n.string("action.clear"))
        alert.addButton(withTitle: PanoL10n.string("action.cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            await model?.flushPendingDelete()
            let deleted = (try? await store.clearHistory()) ?? 0
            PreviewCache.shared.clearAll()
            model?.reload(scope: .all)
            reportClearedCount(deleted)
        }
    }

    private func reportClearedCount(_ deleted: Int) {
        let message = PanoL10n.removedClipsMessage(count: deleted)
        model?.showStatusMessage(message)
        settings?.showCleanupStatus(message)
    }

    private func toggle() {
        guard let panel else { return }
        if panel.isVisible {
            panel.hide()
            return
        }
        panel.show()
        Task { _ = await engine?.tick() }
    }

    private static func storeFolder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if DEBUG
            let name = ProcessInfo.processInfo.environment["PANO_STORE_FOLDER"] ?? "Pano"
        #else
            let name = "Pano"
        #endif
        return base.appendingPathComponent(name, isDirectory: true)
    }
}
