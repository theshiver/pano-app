import AppKit
import SwiftUI

public struct OnboardingView: View {
    @Bindable private var prefs: Preferences
    private let hotKeyStatus: HotKeyStatusModel
    private let supportsAutoPaste: Bool
    private let isDirectDistribution: Bool
    private let onHotKeyChanged: () -> Void
    private let onLaunchAtLoginChanged: (Bool) -> Void
    private let onStart: (_ loadSamples: Bool, _ enableAutoPaste: Bool) -> Void

    @State private var loadSampleClips = true
    @State private var enableAutoPaste = true
    @State private var didRecordHotKey = false
    @Environment(\.colorScheme) private var scheme

    public static let width: CGFloat = 460

    public init(
        prefs: Preferences,
        hotKeyStatus: HotKeyStatusModel = HotKeyStatusModel(),
        supportsAutoPaste: Bool = false,
        isDirectDistribution: Bool = false,
        onHotKeyChanged: @escaping () -> Void = {},
        onLaunchAtLoginChanged: @escaping (Bool) -> Void = { _ in },
        onStart: @escaping (_ loadSamples: Bool, _ enableAutoPaste: Bool) -> Void
    ) {
        self.prefs = prefs
        self.hotKeyStatus = hotKeyStatus
        self.supportsAutoPaste = supportsAutoPaste
        self.isDirectDistribution = isDirectDistribution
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
                    Text("Welcome to Pano")
                        .font(.system(size: 21, weight: .bold))
                        .tracking(-0.3)
                    Text("Local-only clipboard history for macOS.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 20)

            VStack(spacing: 10) {
                featureRow(
                    symbol: "keyboard",
                    title: "Open anywhere with \(prefs.hotKeyDisplay)",
                    detail: supportsAutoPaste
                        ? "Search by word, type:code, or app:xcode. Press Return to paste."
                        : "Search by word, type:code, or app:xcode. Press Return to copy, then ⌘V."
                )
                featureRow(
                    symbol: "wand.and.stars",
                    title: "Transform as you type",
                    detail: "Type json, jwt, b64, or copy a hex colour to convert formats on the fly."
                )
                featureRow(
                    symbol: "text.viewfinder",
                    title: "Screenshots become searchable",
                    detail: "On-device Apple Vision OCR indexes text inside images. Press ⇧⏎ to copy the text."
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
                    Text("Clipboard permission")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(
                        "macOS asks once when Pano reads your clipboard. Choose Always Allow in System Settings so it stays seamless."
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
                    Text("Global shortcut", bundle: .module)
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer(minLength: 8)
                    HotKeyRecorderField(display: prefs.hotKeyDisplay) { code, modifiers, display in
                        prefs.hotKeyCode = code
                        prefs.hotKeyModifiers = modifiers
                        prefs.hotKeyDisplay = display
                        didRecordHotKey = true
                        onHotKeyChanged()
                    }
                    .frame(width: 130, height: 22)
                    .accessibilityLabel(Text("Global shortcut", bundle: .module))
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
                    Text("Launch Pano at login", bundle: .module)
                        .font(.system(size: 12.5))
                }
                .accessibilityLabel(Text("Launch Pano at login", bundle: .module))

                Toggle(isOn: $loadSampleClips) {
                    Text("Load 3 sample clips to try JSON, colours, and OCR", bundle: .module)
                        .font(.system(size: 12.5))
                }
                .accessibilityLabel(Text("Load 3 sample clips to try JSON, colours, and OCR", bundle: .module))

                if supportsAutoPaste {
                    Toggle(isOn: $enableAutoPaste) {
                        Text("Enable automatic paste on Return (uses Accessibility)", bundle: .module)
                            .font(.system(size: 12.5))
                    }
                    .accessibilityLabel(
                        Text("Enable automatic paste on Return (uses Accessibility)", bundle: .module)
                    )
                }
            }
            .padding(.top, 14)

            Button {
                onStart(loadSampleClips, supportsAutoPaste && enableAutoPaste)
            } label: {
                HStack(spacing: 6) {
                    Text("Start Using Pano", bundle: .module)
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

            Text(OnboardingState.privacyFooter(isDirectDistribution: isDirectDistribution))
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
