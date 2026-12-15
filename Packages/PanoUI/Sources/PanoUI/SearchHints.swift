import SwiftUI

/// The empty search field's placeholder: "Search" plus one example filter at a time, each sliding
/// in from below and out through the top every few seconds so people discover the syntax without
/// reading a manual. Reduce Motion swaps immediately without animation.
struct SearchHints: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    static let hints = [
        "type:code", "t:json", "app:xcode", "t:jwt", ">7d", "pinned:", "t:b64", "type:image", "<2h",
    ]

    var body: some View {
        ZStack(alignment: .leading) {
            Text(Self.placeholder(for: Self.hints[index]))
                .id(index)
                .transition(
                    reduceMotion
                        ? .identity
                        : .asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .move(edge: .top).combined(with: .opacity)))
        }
        .font(Theme.searchFont)
        .foregroundStyle(
            contrast == .increased
                ? Theme.secondary(scheme, contrast: contrast)
                : Theme.secondary(scheme, contrast: contrast).opacity(0.7)
        )
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)  // the field's own accessibility label covers it
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { break }
                let next = (index + 1) % Self.hints.count
                if reduceMotion {
                    index = next
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { index = next }
                }
            }
        }
    }

    nonisolated static func placeholder(for hint: String, bundle: Bundle = .module) -> String {
        String(localized: "Search  try \(hint)", bundle: bundle)
    }
}
