import AppKit
import SwiftUI

public struct OnboardingView: View {
    private let hotKeyDisplay: String
    private let supportsAutoPaste: Bool
    private let isAccessibilityTrusted: () -> Bool
    private let onRequestAccessibility: () -> Void
    private let onOpenAccessibilitySettings: () -> Void
    private let onRevealAppInFinder: () -> Void
    private let onDismiss: () -> Void
    private let onStart: (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void

    @State private var loadSampleClips = true
    @State private var enableAutoPaste = true
    @State private var checkForUpdates: Bool
    @State private var accessibilityGranted = false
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
        hotKeyDisplay: String = "⌘⇧V",
        supportsAutoPaste: Bool = false,
        automaticallyChecksForUpdates: Bool = true,
        isAccessibilityTrusted: @escaping () -> Bool = { false },
        onRequestAccessibility: @escaping () -> Void = {},
        onOpenAccessibilitySettings: @escaping () -> Void = {},
        onRevealAppInFinder: @escaping () -> Void = {},
        onDismiss: @escaping () -> Void = {},
        onStart: @escaping (_ loadSamples: Bool, _ enableAutoPaste: Bool, _ checkForUpdates: Bool) -> Void
    ) {
        self.hotKeyDisplay = hotKeyDisplay
        self.supportsAutoPaste = supportsAutoPaste
        self._checkForUpdates = State(initialValue: automaticallyChecksForUpdates)
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onRequestAccessibility = onRequestAccessibility
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onRevealAppInFinder = onRevealAppInFinder
        self.onDismiss = onDismiss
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
                    title: String(localized: "Open anywhere with \(hotKeyDisplay)", bundle: .module),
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

            VStack(alignment: .leading, spacing: 6) {
                Toggle(
                    String(localized: "Load 3 sample clips to try JSON, colours, and OCR", bundle: .module),
                    isOn: $loadSampleClips
                )
                .font(.system(size: 12.5))
                if supportsAutoPaste {
                    Toggle(
                        String(localized: "Enable automatic paste on Return (uses Accessibility)", bundle: .module),
                        isOn: $enableAutoPaste
                    )
                    .font(.system(size: 12.5))
                    if enableAutoPaste {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(accessibilityGranted ? Color.green : Color.orange)
                                    .frame(width: 8, height: 8)
                                    .accessibilityHidden(true)
                                Text(
                                    accessibilityGranted
                                        ? String(localized: "Accessibility permission granted", bundle: .module)
                                        : String(
                                            localized: "Accessibility permission needed in System Settings",
                                            bundle: .module
                                        )
                                )
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            }
                            if !accessibilityGranted {
                                HStack(spacing: 8) {
                                    Button {
                                        onRequestAccessibility()
                                        accessibilityGranted = isAccessibilityTrusted()
                                    } label: {
                                        Text(String(localized: "Grant Accessibility…", bundle: .module))
                                    }
                                    .controlSize(.small)
                                    .pointer()
                                    .accessibilityLabel(
                                        String(localized: "Request Accessibility permission", bundle: .module)
                                    )

                                    Button(action: onOpenAccessibilitySettings) {
                                        Text(String(localized: "Open System Settings…", bundle: .module))
                                    }
                                    .controlSize(.small)
                                    .pointer()
                                    .accessibilityLabel(
                                        String(localized: "Open Accessibility settings", bundle: .module)
                                    )

                                    Button(action: onRevealAppInFinder) {
                                        Text(String(localized: "Show Pano in Finder", bundle: .module))
                                    }
                                    .controlSize(.small)
                                    .pointer()
                                    .accessibilityLabel(
                                        String(localized: "Reveal Pano in Finder", bundle: .module)
                                    )
                                }
                            }
                        }
                        .padding(.leading, 20)
                    }
                    Toggle(
                        String(localized: "Check for updates automatically via GitHub Releases", bundle: .module),
                        isOn: $checkForUpdates
                    )
                    .font(.system(size: 12.5))
                }
            }
            .padding(.top, 14)

            Button {
                onStart(loadSampleClips, supportsAutoPaste && enableAutoPaste, supportsAutoPaste && checkForUpdates)
            } label: {
                HStack(spacing: 6) {
                    Text(String(localized: "Start Using Pano", bundle: .module))
                    Text(hotKeyDisplay).opacity(0.75)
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
            .padding(.top, 16)

            Text(Self.footerText(supportsAutoPaste: supportsAutoPaste))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 10)
        }
        .padding(EdgeInsets(top: 32, leading: 26, bottom: 20, trailing: 26))
        .frame(width: Self.width)
        .onAppear {
            accessibilityGranted = isAccessibilityTrusted()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = isAccessibilityTrusted()
        }
        .onDisappear {
            onDismiss()
        }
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
