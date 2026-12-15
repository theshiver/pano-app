import AppKit
import SwiftUI

struct StatusBar: View {
    let shown: Int
    let total: Int
    let bytes: Int64
    let filtered: Bool
    let hasPendingDelete: Bool
    let statusMessage: String?
    let onUndo: () -> Void
    let updateVersion: String?
    let openUpdates: () -> Void
    let dismissUpdate: () -> Void
    let openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        HStack(spacing: 8) {
            if hasPendingDelete {
                undoBanner
                    .transition(reduceMotion ? .identity : .opacity)
            } else if let statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(statusMessage)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(statusMessage)
                .transition(reduceMotion ? .identity : .opacity)
            } else {
                HStack(spacing: 8) {
                    Text(Self.itemCountText(shown: shown, total: total, filtered: filtered))
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                }
                .accessibilityElement(children: .combine)
                .transition(reduceMotion ? .identity : .opacity)
            }

            if !hasPendingDelete, let updateVersion {
                Button(action: openUpdates) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 10))
                        Text("v\(updateVersion)")
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Theme.selectionFill(scheme, contrast: contrast))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Theme.selectionBorder(contrast), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .focusable(false)
                .pointer()
                .help(String(localized: "Pano v\(updateVersion) is available — click to update", bundle: .module))
                .accessibilityLabel(String(localized: "Update available, version \(updateVersion)", bundle: .module))
                .contextMenu {
                    Button(String(localized: "Dismiss for v\(updateVersion)", bundle: .module), action: dismissUpdate)
                }
            }

            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .help(String(localized: "Settings (⌘,)", bundle: .module))
            .accessibilityLabel(String(localized: "Settings", bundle: .module))
        }
        .font(Theme.chipFont)
        .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
        .padding(.horizontal, 12)
        .frame(height: Theme.statusHeight)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .animation(reduceMotion ? .linear(duration: 0) : .easeInOut(duration: 0.15), value: hasPendingDelete)
        .animation(reduceMotion ? .linear(duration: 0) : .easeInOut(duration: 0.15), value: statusMessage)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    private var undoBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(PanoL10n.string("status.clipDeleted"))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: onUndo) {
                HStack(spacing: 4) {
                    Text(PanoL10n.string("action.undo"))
                        .fontWeight(.semibold)
                    Text("⌘Z")
                        .opacity(0.75)
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(Theme.accent.opacity(scheme == .dark ? 0.22 : 0.14))
                )
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .help(PanoL10n.string("status.undoHelp"))
            .accessibilityLabel(PanoL10n.string("accessibility.undoDelete"))
            .accessibilityHint(PanoL10n.string("accessibility.undoDeleteHint"))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PanoL10n.string("accessibility.undoBanner"))
    }

    nonisolated static func itemCountText(
        shown: Int, total: Int, filtered: Bool, bundle: Bundle = .module
    ) -> String {
        if filtered {
            return String(localized: "\(shown) of \(total) items", bundle: bundle)
        }
        return String(localized: "\(total) items", bundle: bundle)
    }
}
