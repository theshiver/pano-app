import AppKit
import PanoStore
import SwiftUI

struct ClipRow: View, Equatable {
    let item: ClipListItem
    let isSelected: Bool
    let quickRank: Int?
    let showLanguage: Bool
    let loadThumbnail: @MainActor @Sendable (Int64) async -> NSImage?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false
    @State private var thumbnail: NSImage?

    init(
        item: ClipListItem,
        isSelected: Bool,
        quickRank: Int? = nil,
        showLanguage: Bool = true,
        loadThumbnail: @escaping @MainActor @Sendable (Int64) async -> NSImage? = { _ in nil }
    ) {
        self.item = item
        self.isSelected = isSelected
        self.quickRank = quickRank
        self.showLanguage = showLanguage
        self.loadThumbnail = loadThumbnail
    }

    nonisolated static func == (lhs: ClipRow, rhs: ClipRow) -> Bool {
        lhs.item == rhs.item
            && lhs.isSelected == rhs.isSelected
            && lhs.quickRank == rhs.quickRank
            && lhs.showLanguage == rhs.showLanguage
    }

    var body: some View {
        let preview = firstLine
        let meta = metadata

        HStack(spacing: 8) {
            kindBadge
                .frame(width: Theme.dotSize, height: Theme.dotSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.isMasked ? "••••••••" : preview)
                    .font(Theme.rowContent)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(meta)
                    .font(Theme.rowMeta)
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.brandAccent)
                    .accessibilityHidden(true)
            }
            if let quickRank {
                Text("⌘\(quickRank)")
                    .font(Theme.rowMeta)
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.selectionFill(scheme, contrast: contrast)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Theme.selectionBorder(contrast), lineWidth: 0.75)
                    )
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowCorner)
                .fill(rowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.rowCorner)
                .strokeBorder(isSelected ? Theme.selectionBorder(contrast) : .clear, lineWidth: 1.25)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .task(id: item.id) {
            guard item.kind == .image else { return }
            if let cached = PreviewCache.shared.thumbnail(for: item.id) {
                thumbnail = cached
                return
            }
            thumbnail = await loadThumbnail(item.id)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(for: item, preview: preview, metadata: meta))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private var rowFill: Color {
        if isSelected {
            return Theme.selectionFill(scheme, contrast: contrast)
        }
        if hovered {
            return Theme.subtleFill(scheme, contrast: contrast)
        }
        return .clear
    }

    var firstLine: String {
        Self.previewLine(for: item)
    }

    var metadata: String {
        var parts: [String] = []
        if item.isMasked {
            parts.append(contentsOf: MaskedCopy.rowMetadataParts(for: item))
        }
        if showLanguage, !item.isMasked, item.kind == .code, let language = PreviewCache.shared.language(for: item) {
            parts.append(language.rawValue)
        }
        if let source = item.sourceName ?? item.sourceBundleId { parts.append(source) }
        parts.append(Self.age(item.lastSeenAt))
        if item.copyCount > 1 { parts.append("×\(item.copyCount)") }
        return parts.joined(separator: " · ")
    }

    var accessibilityText: String {
        Self.accessibilityText(for: item, preview: firstLine, metadata: metadata)
    }

    nonisolated static func previewLine(for item: ClipListItem) -> String {
        guard let content = item.content, !content.isEmpty else { return placeholder(for: item.kind) }
        return String(content.prefix(200).prefix { !$0.isNewline })
    }

    nonisolated static func placeholder(for kind: Clip.Kind) -> String {
        switch kind {
        case .image: return String(localized: "Image", bundle: .module)
        case .file: return String(localized: "File", bundle: .module)
        default: return ""
        }
    }

    nonisolated static func accessibilityText(
        for item: ClipListItem, preview: String? = nil, metadata: String
    ) -> String {
        var parts: [String] = [kindDisplayName(item.kind)]
        let summary = item.isMasked ? MaskedCopy.hiddenLabel() : (preview ?? previewLine(for: item))
        if !summary.isEmpty { parts.append(summary) }
        if item.isPinned { parts.append(String(localized: "pinned", bundle: .module)) }
        if !metadata.isEmpty { parts.append(metadata) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var kindBadge: some View {
        if item.kind == .image, let thumb = PreviewCache.shared.thumbnail(for: item.id) ?? thumbnail {
            Image(nsImage: thumb)
                .resizable()
                .scaledToFill()
                .frame(width: Theme.dotSize, height: Theme.dotSize)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(
                            Theme.border(scheme, contrast: contrast),
                            lineWidth: contrast == .increased ? 1 : 0.5
                        )
                )
        } else if item.kind == .colour, let swatch = PreviewCache.shared.swatchColor(for: item) {
            RoundedRectangle(cornerRadius: 5)
                .fill(swatch)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(
                            Theme.border(scheme, contrast: contrast),
                            lineWidth: contrast == .increased ? 1 : 0.5
                        )
                )
        } else {
            let (symbol, tint) = kindStyle
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: Theme.dotSize, height: Theme.dotSize)
                .background(RoundedRectangle(cornerRadius: 5).fill(tint.opacity(0.14)))
        }
    }

    private var kindStyle: (String, Color) {
        switch item.kind {
        case .url: return ("link", .blue)
        case .image: return ("photo", .purple)
        case .file: return ("doc", .orange)
        case .colour: return ("paintpalette", .pink)
        case .code: return ("chevron.left.forwardslash.chevron.right", .green)
        case .richtext: return ("textformat", .teal)
        case .text: return ("text.alignleft", Theme.secondary(scheme, contrast: contrast))
        }
    }

    nonisolated static func kindDisplayName(_ kind: Clip.Kind, bundle: Bundle = .module) -> String {
        switch kind {
        case .text: return String(localized: "text", bundle: bundle)
        case .url: return String(localized: "URL", bundle: bundle)
        case .image: return String(localized: "image", bundle: bundle)
        case .file: return String(localized: "file", bundle: bundle)
        case .colour: return String(localized: "colour", bundle: bundle)
        case .code: return String(localized: "code", bundle: bundle)
        case .richtext: return String(localized: "rich text", bundle: bundle)
        }
    }

    nonisolated static func age(_ date: Date, relativeTo now: Date = Date(), bundle: Bundle = .module) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return String(localized: "now", bundle: bundle)
        case ..<3600: return String(localized: "\(seconds / 60)m", bundle: bundle)
        case ..<86400: return String(localized: "\(seconds / 3600)h", bundle: bundle)
        default: return String(localized: "\(seconds / 86400)d", bundle: bundle)
        }
    }
}
