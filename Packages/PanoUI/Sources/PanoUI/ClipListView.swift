import AppKit
import PanoStore
import SwiftUI

struct ClipListView: View {
    let model: PanelModel
    @State private var lastClick: (id: Int64, at: Date)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let quickRanks = Self.quickRanks(for: model.items, commandHeld: model.commandHeld)
        let loadThumbnail: @MainActor @Sendable (Int64) async -> NSImage? = { [model] id in
            await model.thumbnail(for: id)
        }

        ScrollViewReader { proxy in
            ScrollView {
                if model.items.isEmpty {
                    emptyState
                }
                LazyVStack(spacing: 2) {
                    ForEach(model.items) { item in
                        ClipRow(
                            item: item,
                            isSelected: item.id == model.selectedId,
                            quickRank: quickRanks[item.id],
                            showLanguage: model.highlightCode,
                            loadThumbnail: loadThumbnail
                        )
                        .equatable()
                        .id(item.id)
                        .draggable(ClipDrag(item))
                        .onTapGesture { click(item.id) }
                        .accessibilityAction { model.copyItem(item.id, plainText: false) }
                        .accessibilityAction(named: String(localized: "Select", bundle: .module)) {
                            model.select(item.id)
                        }
                        .accessibilityAction(named: pasteVerb) { model.copyItem(item.id, plainText: false) }
                        .accessibilityAction(named: pastePlainVerb) {
                            model.copyItem(item.id, plainText: true)
                        }
                        .accessibilityAction(
                            named: item.isPinned
                                ? String(localized: "Unpin", bundle: .module)
                                : String(localized: "Pin", bundle: .module)
                        ) {
                            model.togglePin(item.id)
                        }
                        .accessibilityAction(named: String(localized: "Delete", bundle: .module)) {
                            model.deleteItem(item.id)
                        }
                        .contextMenu { rowContextMenu(for: item) }
                        .pointer()
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selectedId) { _, new in
                if let new { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    nonisolated static func quickRanks(for items: [ClipListItem], commandHeld: Bool) -> [Int64: Int] {
        guard commandHeld else { return [:] }
        var ranks: [Int64: Int] = [:]
        ranks.reserveCapacity(min(items.count, 9))
        for (offset, item) in items.prefix(9).enumerated() {
            ranks[item.id] = offset + 1
        }
        return ranks
    }

    private func click(_ id: Int64) {
        let now = Date()
        if let last = lastClick, last.id == id, now.timeIntervalSince(last.at) < NSEvent.doubleClickInterval {
            lastClick = nil
            model.select(id)
            model.pasteSelected()
            return
        }
        lastClick = (id, now)
        model.select(id)
    }

    private var pasteVerb: String {
        model.autoPasteActive ? String(localized: "Paste", bundle: .module) : String(localized: "Copy", bundle: .module)
    }

    private var pastePlainVerb: String {
        model.autoPasteActive
            ? String(localized: "Paste as Plain Text", bundle: .module)
            : String(localized: "Copy as Plain Text", bundle: .module)
    }

    @ViewBuilder private func rowContextMenu(for item: ClipListItem) -> some View {
        Button(pasteVerb) { model.copyItem(item.id, plainText: false) }
        Button(pastePlainVerb) { model.copyItem(item.id, plainText: true) }
        if item.isPinned || !item.isMasked {
            Divider()
            Button(
                item.isPinned ? String(localized: "Unpin", bundle: .module) : String(localized: "Pin", bundle: .module)
            ) { model.togglePin(item.id) }
            if !item.isMasked, !model.pinboards.isEmpty {
                Menu(String(localized: "Add to Pinboard", bundle: .module)) {
                    ForEach(model.pinboards) { board in
                        Button(board.name) { model.addClip(item.id, toPinboard: board.id) }
                    }
                }
            }
        }
        Divider()
        Button(String(localized: "Delete", bundle: .module), role: .destructive) { model.deleteItem(item.id) }
    }

    @ViewBuilder private var emptyState: some View {
        let searching =
            !model.query.trimmingCharacters(in: .whitespaces).isEmpty || model.selectedAppId != nil
        let board = model.pinboards.first { $0.id == model.selectedPinboardId }
        VStack(spacing: 6) {
            Image(
                systemName: board != nil ? (board?.icon ?? "pin") : searching ? "magnifyingglass" : "doc.on.clipboard"
            )
            .font(.system(size: 22))
            .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            Text(
                board.map { String(localized: "Nothing on “\($0.name)” yet", bundle: .module) }
                    ?? (searching
                        ? String(localized: "No results", bundle: .module)
                        : String(localized: "No clipboard history yet", bundle: .module))
            )
            .font(Theme.rowContent)
            .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            if board != nil {
                Text(
                    String(
                        localized:
                            "Drag a clip here, or press ⌘⇧\(model.pinboards.firstIndex { $0.id == board?.id }.map { $0 + 1 } ?? 1).",
                        bundle: .module)
                )
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            } else if !searching {
                Text(String(localized: "Copy something and it appears here.", bundle: .module))
                    .font(Theme.rowMeta)
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .accessibilityElement(children: .combine)
    }
}
