import SwiftUI

/// Presentation mode for `PasteHintView` and `PasteHintController`.
public enum PasteHintMode: Sendable, Equatable {
    /// Standard copy-only hint ("Copied. Press ⌘V to paste it.").
    case copyOnly
    /// Direct distribution recovery card shown when Auto-Paste is enabled but Accessibility trust is missing.
    case autoPasteNeedsAccessibility
}

/// The card shown after ⏎: the clip is on the clipboard, press ⌘V. Without it the panel just
/// disappears and nothing happens where the user is looking, which reads as a broken app rather
/// than as "now press ⌘V". Pano does not paste into other apps (docs/adr/0008), so this is the
/// whole interaction for someone who has not learned it yet.
///
/// Lives in a non-activating panel (`PasteHintController`): the user is about to press ⌘V in their
/// own app, so this must never take key focus.
public struct PasteHintView: View {
    private let mode: PasteHintMode
    private let onDismiss: () -> Void
    private let onOpenAccessibilitySettings: () -> Void
    private let onRevealAppInFinder: () -> Void
    private let onOpenSetupGuide: () -> Void

    @Environment(\.colorScheme) private var scheme

    public static let width: CGFloat = 400

    public init(
        mode: PasteHintMode = .copyOnly,
        onDismiss: @escaping () -> Void,
        onOpenAccessibilitySettings: @escaping () -> Void = {},
        onRevealAppInFinder: @escaping () -> Void = {},
        onOpenSetupGuide: @escaping () -> Void = {}
    ) {
        self.mode = mode
        self.onDismiss = onDismiss
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onRevealAppInFinder = onRevealAppInFinder
        self.onOpenSetupGuide = onOpenSetupGuide
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("⌘V")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .frame(width: 38, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.tertiary, lineWidth: 1)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                switch mode {
                case .copyOnly:
                    Text(LocalizedStringKey("Copied. Press ⌘V to paste it."), bundle: .module)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: onDismiss) {
                        Text(LocalizedStringKey("Don't remind me"), bundle: .module)
                    }
                    .buttonStyle(.link)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                    .pointer()
                    .accessibilityLabel(Text(LocalizedStringKey("Dismiss copy hint"), bundle: .module))

                case .autoPasteNeedsAccessibility:
                    Text(LocalizedStringKey("Copied. Press ⌘V to paste."), bundle: .module)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(
                        LocalizedStringKey(
                            "Auto-Paste needs Accessibility permission (macOS resets it after updates)."
                        ),
                        bundle: .module
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button(action: onOpenAccessibilitySettings) {
                            Text(LocalizedStringKey("Open System Settings…"), bundle: .module)
                        }
                        .controlSize(.small)
                        .pointer()
                        .accessibilityLabel(
                            Text(LocalizedStringKey("Open Accessibility settings"), bundle: .module)
                        )

                        Button(action: onRevealAppInFinder) {
                            Text(LocalizedStringKey("Show Pano in Finder"), bundle: .module)
                        }
                        .controlSize(.small)
                        .pointer()
                        .accessibilityLabel(
                            Text(LocalizedStringKey("Reveal Pano in Finder"), bundle: .module)
                        )

                        Button(action: onOpenSetupGuide) {
                            Text(LocalizedStringKey("Setup guide"), bundle: .module)
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11.5))
                        .pointer()
                        .accessibilityLabel(
                            Text(LocalizedStringKey("Open Auto-Paste setup guide"), bundle: .module)
                        )
                    }
                    Button(action: onDismiss) {
                        Text(LocalizedStringKey("Dismiss for this version"), bundle: .module)
                    }
                    .buttonStyle(.link)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 11.5))
                    .pointer()
                    .accessibilityLabel(
                        Text(
                            LocalizedStringKey("Dismiss Accessibility recovery notice for this version"),
                            bundle: .module
                        )
                    )
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.18), radius: 18, y: 8)
        .padding(20)  // room for the shadow inside the borderless window
    }
}
