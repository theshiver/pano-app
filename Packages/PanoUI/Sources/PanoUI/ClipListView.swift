import AppKit
import PanoStore
import SwiftUI

struct ClipListView: View {
    let model: PanelModel
    @State private var lastClick: (id: Int64, at: Date)?
    @Environment(\.colorScheme) private var scheme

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

    @ViewBuilder private func rowContextMenu(for item: ClipListItem) -> some View {
        let verb = model.autoPasteActive ? "Paste" : "Copy"
        Button(verb) { model.copyItem(item.id, plainText: false) }
        Button("\(verb) as Plain Text") { model.copyItem(item.id, plainText: true) }
        Divider()
        Button(item.isPinned ? "Unpin" : "Pin") { model.togglePin(item.id) }
        if !model.pinboards.isEmpty {
            Menu("Add to Pinboard") {
                ForEach(model.pinboards) { board in
                    Button(board.name) { model.addClip(item.id, toPinboard: board.id) }
                }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { model.deleteItem(item.id) }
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
            .foregroundStyle(Theme.secondary(scheme))
            Text(board.map { "Nothing on “\($0.name)” yet" } ?? (searching ? "No results" : "No clipboard history yet"))
                .font(Theme.rowContent)
                .foregroundStyle(Theme.secondary(scheme))
            if board != nil {
                Text(
                    "Drag a clip here, or press ⌘⇧\(model.pinboards.firstIndex { $0.id == board?.id }.map { $0 + 1 } ?? 1)."
                )
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme))
            } else if !searching {
                Text("Copy something and it appears here.")
                    .font(Theme.rowMeta)
                    .foregroundStyle(Theme.secondary(scheme))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .accessibilityElement(children: .combine)
    }
}
