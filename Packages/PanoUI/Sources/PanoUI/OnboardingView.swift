import AppKit
import SwiftUI

public struct OnboardingView: View {
    @Bindable private var prefs: Preferences
    private let hotKeyStatus: HotKeyStatusModel
    private let supportsAutoPaste: Bool
    private let isDirectDistribution: Bool
    private let onHotKeyChanged: () -> Void
    private let onLaunchAtLoginChanged: (Bool) -> Void
    private let onStart: (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void

    @State private var loadSampleClips = true
    @State private var enableAutoPaste = true
    @State private var checkForUpdates: Bool
    @State private var didRecordHotKey = false
    @Environment(\.colorScheme) private var scheme

    public static let width: CGFloat = 460

    public static func footerText(supportsAutoPaste: Bool) -> String {
        if supportsAutoPaste {
            return String(
                localized: "Free and open source (MIT). Clipboard data stays local. Optional update checks use GitHub.",
                bundle: .module)
        }
        return String(localized: "Free and open source (MIT). Zero telemetry, zero network access.", bundle: .module)
    }

    public init(
        prefs: Preferences,
        hotKeyStatus: HotKeyStatusModel = HotKeyStatusModel(),
        supportsAutoPaste: Bool = false,
        isDirectDistribution: Bool = false,
        automaticallyChecksForUpdates: Bool = true,
        onHotKeyChanged: @escaping () -> Void = {},
        onLaunchAtLoginChanged: @escaping (Bool) -> Void = { _ in },
        onStart: @escaping (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    ) {
        self.prefs = prefs
        self.hotKeyStatus = hotKeyStatus
        self.supportsAutoPaste = supportsAutoPaste
        self.isDirectDistribution = isDirectDistribution
        self._checkForUpdates = State(initialValue: automaticallyChecksForUpdates)
        self.onHotKeyChanged = onHotKeyChanged
        self.onLaunchAtLoginChanged = onLaunchAtLoginChanged
        self.onStart = onStart
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Welcome to Pano", bundle: .module))
                        .font(.system(size: 21, weight: .bold))
                        .tracking(-0.3)
                    Text(String(localized: "Local-only clipboard history for macOS.", bundle: .module))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 20)

            VStack(spacing: 10) {
                featureRow(
                    symbol: "keyboard",
                    title: String(localized: "Open anywhere with \(prefs.hotKeyDisplay)", bundle: .module),
                    detail: supportsAutoPaste
                        ? String(
                            localized: "Search by word, type:code, or app:xcode. Press Return to paste.",
                            bundle: .module)
                        : String(
                            localized: "Search by word, type:code, or app:xcode. Press Return to copy, then ⌘V.",
                            bundle: .module)
                )
                featureRow(
                    symbol: "wand.and.stars",
                    title: String(localized: "Transform as you type", bundle: .module),
                    detail: String(
                        localized: "Type json, jwt, b64, or copy a hex colour to convert formats on the fly.",
                        bundle: .module)
                )
                featureRow(
                    symbol: "text.viewfinder",
                    title: String(localized: "Screenshots become searchable", bundle: .module),
                    detail: String(
                        localized: "On-device Apple Vision OCR indexes text inside images. Press ⇧⏎ to copy the text.",
                        bundle: .module)
                )
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 0.5)
            )

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.brandAccent)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Clipboard permission", bundle: .module))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(
                        String(
                            localized:
                                "macOS asks once when Pano reads your clipboard. Choose Always Allow in System Settings so it stays seamless.",
                            bundle: .module)
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.warmSand.opacity(scheme == .dark ? 0.08 : 0.45))
            )
            .padding(.top, 14)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(String(localized: "Global shortcut", bundle: .module))
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer(minLength: 8)
                    HotKeyRecorderField(display: prefs.hotKeyDisplay) { code, modifiers, display in
                        prefs.hotKeyCode = code
                        prefs.hotKeyModifiers = modifiers
                        prefs.hotKeyDisplay = display
                        didRecordHotKey = true
                        onHotKeyChanged()
                    }
                    .frame(width: 150, height: 22)
                    .accessibilityLabel(Text(String(localized: "Global shortcut", bundle: .module)))
                    .accessibilityValue(Text(prefs.hotKeyDisplay))
                }

                if !hotKeyStatus.status.isRegistered || didRecordHotKey {
                    hotKeyFeedbackRow
                }

                Toggle(
                    isOn: Binding(
                        get: { prefs.launchAtLogin },
                        set: { enabled in
                            prefs.launchAtLogin = enabled
                            onLaunchAtLoginChanged(enabled)
                        }
                    )
                ) {
                    Text(String(localized: "Launch Pano at login", bundle: .module))
                        .font(.system(size: 12.5))
                }
                .accessibilityLabel(Text(String(localized: "Launch Pano at login", bundle: .module)))

                Toggle(isOn: $loadSampleClips) {
                    Text(String(localized: "Load 3 sample clips to try JSON, colours, and OCR", bundle: .module))
                        .font(.system(size: 12.5))
                }
                .accessibilityLabel(
                    Text(String(localized: "Load 3 sample clips to try JSON, colours, and OCR", bundle: .module))
                )

                if supportsAutoPaste {
                    Toggle(isOn: $enableAutoPaste) {
                        Text(
                            String(
                                localized: "Enable automatic paste on Return (uses Accessibility)",
                                bundle: .module)
                        )
                        .font(.system(size: 12.5))
                    }
                    .accessibilityLabel(
                        Text(
                            String(
                                localized: "Enable automatic paste on Return (uses Accessibility)",
                                bundle: .module)
                        )
                    )
                    Toggle(isOn: $checkForUpdates) {
                        Text(
                            String(
                                localized: "Check for updates automatically via GitHub Releases",
                                bundle: .module)
                        )
                        .font(.system(size: 12.5))
                    }
                    .accessibilityLabel(
                        Text(
                            String(
                                localized: "Check for updates automatically via GitHub Releases",
                                bundle: .module)
                        )
                    )
                }
            }
            .padding(.top, 14)

            Button {
                onStart(loadSampleClips, supportsAutoPaste && enableAutoPaste, supportsAutoPaste && checkForUpdates)
            } label: {
                HStack(spacing: 6) {
                    Text(String(localized: "Start Using Pano", bundle: .module))
                    Text(prefs.hotKeyDisplay).opacity(0.75)
                }
                .font(.system(size: 13.5, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brandAccent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .pointer()
            .accessibilityLabel(Text("Start Using Pano", bundle: .module))
            .padding(.top, 16)

            Text(Self.footerText(supportsAutoPaste: isDirectDistribution || supportsAutoPaste))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 10)
        }
        .padding(EdgeInsets(top: 32, leading: 26, bottom: 20, trailing: 26))
        .frame(width: Self.width)
    }

    private var hotKeyFeedbackRow: some View {
        let message = hotKeyStatus.status.statusMessage(for: prefs.hotKeyDisplay)
        let isReady = hotKeyStatus.status.isRegistered
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(isReady ? Color.green : Color.orange)
                .padding(.top, 1)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(isReady ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(message))
    }

    private func featureRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.brandAccent)
                .frame(width: 24, height: 24)
                .background(Theme.brandAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
