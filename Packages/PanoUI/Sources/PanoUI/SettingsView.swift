import AppKit
import PanoStore
import SwiftUI

public struct SettingsView: View {
    @Bindable private var prefs: Preferences
    private let exclusion: ExclusionModel
    private let navigation: SettingsNavigation
    private let update: UpdateModel?
    private let supportsAutoPaste: Bool
    private let isAccessibilityTrusted: () -> Bool
    private let onOpenAccessibilitySettings: () -> Void
    private let onRevealAppInFinder: () -> Void
    private let onRetentionChanged: () -> Void
    private let onLaunchAtLoginChanged: (Bool) -> LaunchAtLoginResult
    private let currentLaunchAtLoginStatus: () -> LaunchAtLoginResult
    private let onOpenLoginItemsSettings: () -> Void
    private let onMenuBarIconChanged: (Bool) -> Void
    private let hotKeyWarning: () -> String?
    private let onHotKeyChanged: (_ code: UInt32, _ modifiers: UInt32, _ display: String) -> String?
    private let onOCRChanged: (Bool) -> Void
    private let onMaskSecretsChanged: (Bool) -> Void
    private let onHighlightChanged: (Bool) -> Void
    private let onThemeChanged: (String) -> Void
    private let onClearLastHour: () -> Void
    private let onClearAllHistory: () -> Void
    private let isCapturePaused: () -> Bool
    private let onToggleCapturePaused: (Bool) -> Void

    @State private var hoveredTab: SettingsTab?
    @State private var capturePaused = false
    @State private var accessibilityGranted = false
    @State private var hotKeyError: String?
    @State private var launchAtLoginMessage: String?

    public init(
        prefs: Preferences,
        exclusion: ExclusionModel,
        navigation: SettingsNavigation = SettingsNavigation(),
        update: UpdateModel? = nil,
        supportsAutoPaste: Bool = false,
        isAccessibilityTrusted: @escaping () -> Bool = { false },
        onOpenAccessibilitySettings: @escaping () -> Void = {},
        onRevealAppInFinder: @escaping () -> Void = {},
        onRetentionChanged: @escaping () -> Void,
        onLaunchAtLoginChanged: @escaping (Bool) -> LaunchAtLoginResult,
        currentLaunchAtLoginStatus: @escaping () -> LaunchAtLoginResult = { LaunchAtLoginResult(isEnabled: false) },
        onOpenLoginItemsSettings: @escaping () -> Void = {},
        onMenuBarIconChanged: @escaping (Bool) -> Void,
        hotKeyWarning: @escaping () -> String? = { nil },
        onHotKeyChanged: @escaping (_ code: UInt32, _ modifiers: UInt32, _ display: String) -> String?,
        onOCRChanged: @escaping (Bool) -> Void,
        onMaskSecretsChanged: @escaping (Bool) -> Void,
        onHighlightChanged: @escaping (Bool) -> Void,
        onThemeChanged: @escaping (String) -> Void,
        onClearLastHour: @escaping () -> Void = {},
        onClearAllHistory: @escaping () -> Void = {},
        isCapturePaused: @escaping () -> Bool = { false },
        onToggleCapturePaused: @escaping (Bool) -> Void = { _ in }
    ) {
        self.prefs = prefs
        self.exclusion = exclusion
        self.navigation = navigation
        self.update = update
        self.supportsAutoPaste = supportsAutoPaste
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onRevealAppInFinder = onRevealAppInFinder
        self.onRetentionChanged = onRetentionChanged
        self.onLaunchAtLoginChanged = onLaunchAtLoginChanged
        self.currentLaunchAtLoginStatus = currentLaunchAtLoginStatus
        self.onOpenLoginItemsSettings = onOpenLoginItemsSettings
        self.onMenuBarIconChanged = onMenuBarIconChanged
        self.hotKeyWarning = hotKeyWarning
        self.onHotKeyChanged = onHotKeyChanged
        self.onOCRChanged = onOCRChanged
        self.onMaskSecretsChanged = onMaskSecretsChanged
        self.onHighlightChanged = onHighlightChanged
        self.onThemeChanged = onThemeChanged
        self.onClearLastHour = onClearLastHour
        self.onClearAllHistory = onClearAllHistory
        self.isCapturePaused = isCapturePaused
        self.onToggleCapturePaused = onToggleCapturePaused
    }

    public var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            Group {
                switch navigation.selectedTab {
                case .general: general
                case .history: history
                case .privacy: privacy
                case .about: about
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: supportsAutoPaste ? 540 : 470)
        .onAppear {
            capturePaused = isCapturePaused()
            accessibilityGranted = isAccessibilityTrusted()
            hotKeyError = hotKeyWarning()
            let loginStatus = currentLaunchAtLoginStatus()
            prefs.launchAtLogin = loginStatus.isEnabled
            launchAtLoginMessage = loginStatus.message
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = isAccessibilityTrusted()
            exclusion.refreshRunningApps()
            let loginStatus = currentLaunchAtLoginStatus()
            prefs.launchAtLogin = loginStatus.isEnabled
            if loginStatus.isEnabled || loginStatus.requiresApproval {
                launchAtLoginMessage = loginStatus.message
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(SettingsTab.allCases) { tab in
                let active = navigation.selectedTab == tab
                let hovered = hoveredTab == tab
                Button {
                    navigation.selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 16, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Theme.accent : Color.primary.opacity(0.68))
                            .overlay(alignment: .topTrailing) {
                                if tab == .about, update?.availableRelease != nil {
                                    Circle()
                                        .fill(Theme.accent)
                                        .frame(width: 6, height: 6)
                                        .offset(x: 4, y: -2)
                                }
                            }
                        Text(tab.label)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.68))
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 78)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                active
                                    ? Theme.accent.opacity(0.14)
                                    : (hovered ? Color.primary.opacity(0.06) : .clear)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .focusEffectDisabled()
                .onHover { hoveredTab = $0 ? tab : (hoveredTab == tab ? nil : hoveredTab) }
                .pointer()
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: General

    private var general: some View {
        Form {
            Section(String(localized: "Panel", bundle: .module)) {
                LabeledContent(String(localized: "Open with", bundle: .module)) {
                    HotKeyRecorderField(display: prefs.hotKeyDisplay) { code, modifiers, display in
                        if let error = onHotKeyChanged(code, modifiers, display) {
                            hotKeyError = error
                            return false
                        }
                        hotKeyError = nil
                        return true
                    }
                    .frame(width: 150, height: 22)
                }
                if let hotKeyError {
                    inlineWarning(hotKeyError)
                }
                Picker(String(localized: "Appears", bundle: .module), selection: $prefs.panelPosition) {
                    Text(String(localized: "Near the cursor", bundle: .module)).tag(PanelPosition.nearCursor)
                    Text(String(localized: "Centred on the active screen", bundle: .module)).tag(
                        PanelPosition.activeScreenCentre)
                }
                Toggle(
                    String(localized: "Launch Pano at login", bundle: .module),
                    isOn: Binding(
                        get: { prefs.launchAtLogin },
                        set: { enabled in
                            let result = onLaunchAtLoginChanged(enabled)
                            prefs.launchAtLogin = result.isEnabled
                            launchAtLoginMessage = result.message
                        }
                    )
                )
                if let launchAtLoginMessage {
                    VStack(alignment: .leading, spacing: 6) {
                        inlineWarning(launchAtLoginMessage)
                        Button(
                            String(localized: "Open Login Items Settings…", bundle: .module),
                            action: onOpenLoginItemsSettings
                        )
                        .pointer()
                        .accessibilityLabel(
                            String(localized: "Open Login Items in System Settings", bundle: .module)
                        )
                    }
                }
                Toggle(
                    String(localized: "Show icon in the menu bar", bundle: .module),
                    isOn: toggle(\.showMenuBarIcon, onMenuBarIconChanged)
                )
                if !prefs.showMenuBarIcon {
                    note(
                        String(
                            localized:
                                "Settings stay reachable from ⚙︎ in the panel's status bar; quit with ⌘Q from this window.",
                            bundle: .module)
                    )
                }
                Toggle(
                    String(localized: "Pause clipboard capture", bundle: .module),
                    isOn: Binding(
                        get: { capturePaused },
                        set: {
                            capturePaused = $0
                            onToggleCapturePaused($0)
                        }
                    )
                )
            }

            if supportsAutoPaste {
                Section(String(localized: "Pasting", bundle: .module)) {
                    Toggle(String(localized: "Paste automatically on Return", bundle: .module), isOn: $prefs.autoPaste)
                    if prefs.autoPaste {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(accessibilityGranted ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(
                                accessibilityGranted
                                    ? String(localized: "Accessibility permission granted", bundle: .module)
                                    : String(
                                        localized: "Accessibility permission needed in System Settings",
                                        bundle: .module)
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            Spacer()
                            Link(
                                String(localized: "Setup guide (macOS 15–27)", bundle: .module),
                                destination: Self.autoPasteGuideURL
                            )
                            .font(.system(size: 11.5))
                            .pointer()
                        }
                        if !accessibilityGranted {
                            HStack(spacing: 8) {
                                Button(
                                    String(localized: "Open System Settings…", bundle: .module),
                                    action: onOpenAccessibilitySettings
                                ).pointer()
                                Button(
                                    String(localized: "Show Pano in Finder", bundle: .module),
                                    action: onRevealAppInFinder
                                ).pointer()
                            }
                            note(
                                String(
                                    localized:
                                        "Add Pano under Privacy & Security → Accessibility (and confirm any device control prompt on macOS 27.3+) so Return sends ⌘V directly.",
                                    bundle: .module)
                            )
                        }
                    }
                }
            }

            Section(String(localized: "Content", bundle: .module)) {
                Toggle(
                    String(localized: "Highlight code", bundle: .module),
                    isOn: toggle(\.highlightCode, onHighlightChanged)
                )
                if prefs.highlightCode {
                    Picker(
                        String(localized: "Theme", bundle: .module),
                        selection: Binding(
                            get: { prefs.syntaxTheme },
                            set: {
                                prefs.syntaxTheme = $0
                                onThemeChanged($0)
                            })
                    ) {
                        ForEach(Preferences.syntaxThemes, id: \.id) { theme in
                            Text(theme.label).tag(theme.id)
                        }
                    }
                }
                Toggle(String(localized: "Render Markdown", bundle: .module), isOn: $prefs.renderMarkdown)
                note(
                    String(
                        localized: "Markdown clips open formatted; ⇧⏎ still copies the raw text.",
                        bundle: .module)
                )
                Toggle(
                    String(localized: "Read text in images", bundle: .module),
                    isOn: toggle(\.ocrEnabled, onOCRChanged)
                )
                note(
                    String(
                        localized: "Makes screenshots searchable. Uses macOS Vision on your Mac; nothing leaves it.",
                        bundle: .module)
                )
            }
        }
        .formStyle(.grouped)
    }

    // MARK: History

    private static let keepDayOptions = [1, 7, 30, 90, 365]

    nonisolated static func retentionDaysLabel(_ days: Int, bundle: Bundle = .module) -> String {
        switch days {
        case 1: return String(localized: "\(1) days", bundle: bundle)
        case 7: return String(localized: "\(1) weeks", bundle: bundle)
        case 30: return String(localized: "\(1) months", bundle: bundle)
        case 90: return String(localized: "\(3) months", bundle: bundle)
        case 365: return String(localized: "\(1) years", bundle: bundle)
        default: return String(localized: "\(days) days", bundle: bundle)
        }
    }

    nonisolated static func retentionHoursLabel(_ hours: Int, bundle: Bundle = .module) -> String {
        String(localized: "\(hours) hours", bundle: bundle)
    }

    private var history: some View {
        Form {
            Section(String(localized: "Retention", bundle: .module)) {
                Picker(
                    String(localized: "Keep text & links for", bundle: .module),
                    selection: Binding(
                        get: { prefs.retentionOtherDays },
                        set: {
                            prefs.retentionOtherDays = $0
                            onRetentionChanged()
                        })
                ) {
                    ForEach(Self.keepDayOptions, id: \.self) { days in
                        Text(Self.retentionDaysLabel(days)).tag(days)
                    }
                    if !Self.keepDayOptions.contains(prefs.retentionOtherDays) {
                        Text(Self.retentionDaysLabel(prefs.retentionOtherDays)).tag(prefs.retentionOtherDays)
                    }
                }
                Picker(
                    String(localized: "Keep images for", bundle: .module),
                    selection: Binding(
                        get: { prefs.retentionImageDays },
                        set: {
                            prefs.retentionImageDays = $0
                            onRetentionChanged()
                        })
                ) {
                    ForEach(Self.keepDayOptions, id: \.self) { days in
                        Text(Self.retentionDaysLabel(days)).tag(days)
                    }
                    if !Self.keepDayOptions.contains(prefs.retentionImageDays) {
                        Text(Self.retentionDaysLabel(prefs.retentionImageDays)).tag(prefs.retentionImageDays)
                    }
                }
                note(
                    String(
                        localized:
                            "Older items are swept automatically. Pinned items and anything on a pinboard are kept forever.",
                        bundle: .module)
                )
            }

            Section(String(localized: "Cleanup", bundle: .module)) {
                HStack(spacing: 10) {
                    Button(String(localized: "Clear Last Hour", bundle: .module), action: onClearLastHour).pointer()
                    Button(
                        String(localized: "Clear All Unpinned…", bundle: .module),
                        role: .destructive,
                        action: onClearAllHistory
                    ).pointer()
                }
                Button(String(localized: "Reset inline tips & copy hint", bundle: .module)) {
                    prefs.copyHintDismissed = false
                    prefs.ocrTipDismissed = false
                    prefs.transformTipDismissed = false
                }
                .pointer()
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Privacy

    private static let secretHourOptions = [1, 4, 12, 24]

    private var privacy: some View {
        Form {
            Section(String(localized: "Secrets", bundle: .module)) {
                Toggle(
                    String(localized: "Hide things that look like secrets", bundle: .module),
                    isOn: toggle(\.maskSecrets, onMaskSecretsChanged)
                )
                Picker(
                    String(localized: "Delete detected secrets after", bundle: .module),
                    selection: Binding(
                        get: { prefs.retentionSecretHours },
                        set: {
                            prefs.retentionSecretHours = $0
                            onRetentionChanged()
                        })
                ) {
                    ForEach(Self.secretHourOptions, id: \.self) { hours in
                        Text(Self.retentionHoursLabel(hours)).tag(hours)
                    }
                    if !Self.secretHourOptions.contains(prefs.retentionSecretHours) {
                        Text(Self.retentionHoursLabel(prefs.retentionSecretHours)).tag(prefs.retentionSecretHours)
                    }
                }
                note(
                    String(
                        localized:
                            "API keys, tokens, card and IBAN numbers are masked in the list. Rule-based and strictly on-device.",
                        bundle: .module)
                )
            }
            Section(String(localized: "Excluded apps", bundle: .module)) {
                if exclusion.apps.isEmpty {
                    note(
                        String(
                            localized:
                                "Nothing copied from an excluded app is ever recorded. Add your password manager here.",
                            bundle: .module)
                    )
                } else {
                    ForEach(exclusion.apps) { app in
                        excludedAppRow(app)
                    }
                }
                HStack(spacing: 8) {
                    runningAppMenu
                    Button(String(localized: "Browse…", bundle: .module)) { exclusion.add() }
                        .pointer()
                        .accessibilityLabel(Text(String(localized: "Browse for apps to exclude", bundle: .module)))
                }
                if let feedback = exclusion.feedbackMessage, !feedback.isEmpty {
                    note(feedback)
                        .accessibilityLabel(Text(feedback))
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { exclusion.refreshRunningApps() }
    }

    private func excludedAppRow(_ app: ExcludedApp) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: PreviewCache.shared.appIcon(for: app.bundleId))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            Text(app.displayName)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            kindMenu(for: app)
            Button(role: .destructive) {
                exclusion.remove(app.bundleId)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .pointer()
            .accessibilityLabel(Text(String(localized: "Remove \(app.displayName)", bundle: .module)))
        }
    }

    private func kindMenu(for app: ExcludedApp) -> some View {
        Menu {
            Button {
                exclusion.updateKinds(for: app.bundleId, kinds: nil)
            } label: {
                if app.excludesAllKinds {
                    Label(String(localized: "All types", bundle: .module), systemImage: "checkmark")
                } else {
                    Text(String(localized: "All types", bundle: .module))
                }
            }
            Divider()
            ForEach(Clip.Kind.allCases, id: \.self) { kind in
                Button {
                    toggleKind(kind, for: app)
                } label: {
                    let label = Self.kindLabel(kind)
                    if !app.excludesAllKinds && app.excludes(kind) {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        } label: {
            Text(kindSummary(for: app))
                .font(.system(size: 12))
        }
        .fixedSize()
        .pointer()
        .accessibilityLabel(Text(String(localized: "Excluded types for \(app.displayName)", bundle: .module)))
        .accessibilityValue(Text(kindSummary(for: app)))
    }

    private var runningAppMenu: some View {
        let excludedIds = Set(exclusion.apps.map(\.bundleId))
        return Menu {
            if exclusion.runningApps.isEmpty {
                Text(String(localized: "No running apps", bundle: .module))
            } else {
                ForEach(exclusion.runningApps) { app in
                    Button {
                        exclusion.addRunningApp(app)
                    } label: {
                        if excludedIds.contains(app.bundleId) {
                            Label(app.displayName, systemImage: "checkmark")
                        } else {
                            Text(app.displayName)
                        }
                    }
                }
            }
        } label: {
            Text(String(localized: "Running App", bundle: .module))
        }
        .fixedSize()
        .pointer()
        .accessibilityLabel(Text(String(localized: "Add running app to exclusions", bundle: .module)))
    }

    private func toggleKind(_ kind: Clip.Kind, for app: ExcludedApp) {
        var next: Set<Clip.Kind>
        if app.excludesAllKinds {
            next = [kind]
        } else {
            next = app.excludedKinds ?? []
            if next.contains(kind) {
                next.remove(kind)
            } else {
                next.insert(kind)
            }
        }
        if next.isEmpty || next.count == Clip.Kind.allCases.count {
            exclusion.updateKinds(for: app.bundleId, kinds: nil)
        } else {
            exclusion.updateKinds(for: app.bundleId, kinds: next)
        }
    }

    private func kindSummary(for app: ExcludedApp) -> String {
        guard let kinds = app.excludedKinds, !kinds.isEmpty, !app.excludesAllKinds else {
            return String(localized: "All types", bundle: .module)
        }
        if kinds.count == 1, let only = kinds.first {
            return Self.kindLabel(only)
        }
        return String(localized: "\(kinds.count) types", bundle: .module)
    }

    private static func kindLabel(_ kind: Clip.Kind) -> String {
        switch kind {
        case .text: return String(localized: "Text", bundle: .module)
        case .richtext: return String(localized: "Rich Text", bundle: .module)
        case .code: return String(localized: "Code", bundle: .module)
        case .url: return String(localized: "URLs", bundle: .module)
        case .colour: return String(localized: "Colours", bundle: .module)
        case .image: return String(localized: "Images", bundle: .module)
        case .file: return String(localized: "Files", bundle: .module)
        }
    }

    // MARK: About

    private var about: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pano").font(.title2.bold())
                        Text(String(localized: "Open-source clipboard manager for macOS", bundle: .module))
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent(String(localized: "Version", bundle: .module), value: Preferences.marketingVersion)
                LabeledContent(
                    String(localized: "Distribution", bundle: .module),
                    value: supportsAutoPaste
                        ? String(localized: "Direct (Auto-Paste enabled)", bundle: .module)
                        : String(localized: "Mac App Store", bundle: .module)
                )
                LabeledContent(String(localized: "Developer", bundle: .module), value: "Can Çetin")
                LabeledContent(
                    String(localized: "Licence", bundle: .module),
                    value: String(localized: "MIT (Open Source)", bundle: .module)
                )
                LabeledContent(String(localized: "Source", bundle: .module)) {
                    Link("github.com/theshiver/pano-app", destination: Self.githubURL).pointer()
                }
                LabeledContent(String(localized: "Website", bundle: .module)) {
                    Link(String(localized: "pano-app.com", bundle: .module), destination: Self.websiteURL).pointer()
                }
                if !supportsAutoPaste {
                    LabeledContent(String(localized: "App Store", bundle: .module)) {
                        Link(String(localized: "Rate Pano", bundle: .module), destination: Self.appStoreReviewURL)
                            .pointer()
                    }
                }
            }
            if let update {
                updatesSection(update)
            }
            Section {
                if update != nil {
                    note(
                        String(
                            localized:
                                "Your clipboard data never leaves this Mac. No account, no sync, no telemetry. Only optional update checks contact GitHub.",
                            bundle: .module)
                    )
                } else {
                    note(
                        String(
                            localized:
                                "Everything stays on this Mac. No account, no sync, no telemetry, no network access at all.",
                            bundle: .module)
                    )
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func updatesSection(_ update: UpdateModel) -> some View {
        Section(String(localized: "Updates", bundle: .module)) {
            switch update.status {
            case .idle:
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Current version: \(Preferences.marketingVersion)", bundle: .module))
                        if let checkedAt = update.lastCheckedAt {
                            let formatted = checkedAt.formatted(date: .abbreviated, time: .shortened)
                            note(String(localized: "Last checked \(formatted)", bundle: .module))
                        }
                    }
                    Spacer()
                    Button(String(localized: "Check for Updates", bundle: .module)) { update.checkNow() }
                        .pointer()
                }
            case .checking:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(String(localized: "Checking for updates…", bundle: .module))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(String(localized: "Check for Updates", bundle: .module)) {}
                        .disabled(true)
                }
            case .upToDate(let checkedAt):
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Pano \(Preferences.marketingVersion) is up to date", bundle: .module))
                        let formatted = checkedAt.formatted(date: .abbreviated, time: .shortened)
                        note(String(localized: "Last checked \(formatted)", bundle: .module))
                    }
                    Spacer()
                    Button(String(localized: "Check for Updates", bundle: .module)) { update.checkNow() }
                        .pointer()
                }
            case .available(let release):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Text(String(localized: "Pano \(release.version) is available", bundle: .module))
                            .fontWeight(.semibold)
                    }
                    if !release.notes.isEmpty {
                        Text(release.notes)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                    }
                    HStack(spacing: 10) {
                        Button(
                            release.downloadURL != nil
                                ? String(localized: "Install & Relaunch", bundle: .module)
                                : String(localized: "Download Update", bundle: .module)
                        ) {
                            update.installAvailable()
                        }
                        .buttonStyle(.borderedProminent)
                        .pointer()
                        Link(String(localized: "Release notes", bundle: .module), destination: release.releasePageURL)
                            .font(.system(size: 12))
                            .pointer()
                    }
                }
                .padding(.vertical, 2)
            case .downloading(let release, let progress):
                let clampedProgress = progress.flatMap { value in
                    value.isFinite ? min(max(value, 0), 1) : nil
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(String(localized: "Downloading Pano \(release.version)…", bundle: .module))
                        Spacer()
                        if let clampedProgress {
                            Text(String(localized: "\(Int((clampedProgress * 100).rounded()))%", bundle: .module))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(minWidth: 34, alignment: .trailing)
                        }
                        Button(String(localized: "Cancel", bundle: .module)) { update.cancelDownload() }
                            .pointer()
                            .accessibilityLabel(String(localized: "Cancel download", bundle: .module))
                    }
                    if let clampedProgress {
                        ProgressView(value: clampedProgress)
                    } else {
                        ProgressView()
                    }
                }
            case .installing(let release):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(String(localized: "Verifying and installing Pano \(release.version)…", bundle: .module))
                        .foregroundStyle(.secondary)
                }
            case .openedInstaller(let release, let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.system(size: 12))
                    HStack(spacing: 10) {
                        Button(String(localized: "Check for Updates", bundle: .module)) { update.checkNow() }
                            .pointer()
                            .accessibilityLabel(String(localized: "Check for updates", bundle: .module))
                        Button(String(localized: "Dismiss", bundle: .module)) { update.dismissOpenedInstaller() }
                            .pointer()
                            .accessibilityLabel(String(localized: "Dismiss installer notice", bundle: .module))
                        Link(String(localized: "Release notes", bundle: .module), destination: release.releasePageURL)
                            .font(.system(size: 12))
                            .pointer()
                    }
                }
            case .failed(let message, let fallbackURL, let release):
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    HStack(spacing: 10) {
                        if release != nil {
                            Button(String(localized: "Retry Install", bundle: .module)) { update.installAvailable() }
                                .pointer()
                                .accessibilityLabel(String(localized: "Retry installing update", bundle: .module))
                        } else {
                            Button(String(localized: "Try Again", bundle: .module)) { update.checkNow() }
                                .pointer()
                                .accessibilityLabel(
                                    String(localized: "Try checking for updates again", bundle: .module))
                        }
                        if let fallbackURL {
                            Link(String(localized: "Open Releases", bundle: .module), destination: fallbackURL)
                                .font(.system(size: 12))
                                .pointer()
                        }
                    }
                }
            }

            Toggle(
                String(localized: "Check for updates automatically", bundle: .module),
                isOn: toggle(\.automaticallyChecksForUpdates, { update.setAutomaticChecks($0) })
            )
        }
    }

    private static let websiteURL = URL(string: "https://pano-app.com") ?? URL(fileURLWithPath: "/")
    private static let githubURL = URL(string: "https://github.com/theshiver/pano-app") ?? URL(fileURLWithPath: "/")
    private static let appStoreReviewURL =
        URL(string: "https://apps.apple.com/app/id6812981549?action=write-review") ?? URL(fileURLWithPath: "/")
    private static let autoPasteGuideURL =
        URL(string: "https://pano-app.com/auto-paste-setup/") ?? URL(fileURLWithPath: "/")

    // MARK: Helpers

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private func inlineWarning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }

    private func toggle(_ keyPath: ReferenceWritableKeyPath<Preferences, Bool>, _ changed: @escaping (Bool) -> Void)
        -> Binding<Bool>
    {
        Binding(
            get: { prefs[keyPath: keyPath] },
            set: {
                prefs[keyPath: keyPath] = $0
                changed($0)
            })
    }
}
