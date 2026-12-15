import SwiftUI

struct StatusBar: View {
    let shown: Int
    let total: Int
    let bytes: Int64
    let filtered: Bool
    let updateVersion: String?
    let openUpdates: () -> Void
    let dismissUpdate: () -> Void
    let openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(Self.itemCountText(shown: shown, total: total, filtered: filtered))
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            .accessibilityElement(children: .combine)

            if let updateVersion {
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
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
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
