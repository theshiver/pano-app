import AppKit
import SwiftUI

public struct StoreErrorView: View {
    private let model: StoreErrorModel
    private let onRetry: () -> Void
    private let onRevealFolder: () -> Void
    private let onBackupAndReset: () -> Void
    private let onQuit: () -> Void

    @Environment(\.colorScheme) private var scheme

    public static let width: CGFloat = 460

    public init(
        model: StoreErrorModel,
        onRetry: @escaping () -> Void,
        onRevealFolder: @escaping () -> Void,
        onBackupAndReset: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.model = model
        self.onRetry = onRetry
        self.onRevealFolder = onRevealFolder
        self.onBackupAndReset = onBackupAndReset
        self.onQuit = onQuit
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 60, height: 60)
                        .accessibilityHidden(true)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.orange)
                        .background(
                            Circle()
                                .fill(Color(nsColor: .windowBackgroundColor))
                                .padding(-2)
                        )
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(PanoL10n.string("storeError.title"))
                        .font(.system(size: 19, weight: .bold))
                        .tracking(-0.3)
                    Text(PanoL10n.string("storeError.subtitle"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(PanoL10n.string("storeError.detailsLabel"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(model.errorMessage)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    Text(PanoL10n.string("storeError.folderLabel"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(model.storeFolderPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 0.5)
            )

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.brandAccent)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(PanoL10n.string("storeError.backupCalloutTitle"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(PanoL10n.string("storeError.backupCalloutBody"))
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

            if let statusMessage = model.statusMessage {
                Text(statusMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .accessibilityLabel(statusMessage)
                    .transition(reduceMotion ? .identity : .opacity)
            }

            VStack(spacing: 8) {
                Button(action: onRetry) {
                    Text(PanoL10n.string("storeError.action.retry"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brandAccent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .pointer()
                .accessibilityLabel(PanoL10n.string("storeError.action.retry"))
                .accessibilityHint(PanoL10n.string("storeError.accessibility.retryHint"))

                HStack(spacing: 8) {
                    Button(action: onRevealFolder) {
                        Text(PanoL10n.string("storeError.action.revealFolder"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.regular)
                    .pointer()
                    .accessibilityLabel(PanoL10n.string("storeError.action.revealFolder"))
                    .accessibilityHint(PanoL10n.string("storeError.accessibility.revealFolderHint"))

                    Button(action: onBackupAndReset) {
                        Text(PanoL10n.string("storeError.action.backupAndReset"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.regular)
                    .pointer()
                    .accessibilityLabel(PanoL10n.string("storeError.action.backupAndReset"))
                    .accessibilityHint(PanoL10n.string("storeError.accessibility.backupAndResetHint"))
                }

                Button(role: .cancel, action: onQuit) {
                    Text(PanoL10n.string("storeError.action.quit"))
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .pointer()
                .accessibilityLabel(PanoL10n.string("storeError.action.quit"))
                .accessibilityHint(PanoL10n.string("storeError.accessibility.quitHint"))
            }
            .padding(.top, 16)
        }
        .padding(EdgeInsets(top: 30, leading: 26, bottom: 20, trailing: 26))
        .frame(width: Self.width)
        .animation(reduceMotion ? .linear(duration: 0) : .easeInOut(duration: 0.15), value: model.statusMessage)
        .animation(reduceMotion ? .linear(duration: 0) : .easeInOut(duration: 0.15), value: model.errorMessage)
    }
}
