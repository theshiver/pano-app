import AppKit
import PanoStore
import SwiftUI

public struct PanelView: View {
    @State private var model: PanelModel
    @FocusState private var searchFocused: Bool
    @State private var lastClick: (id: Int64, at: Date)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(model: PanelModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                rail
                Divider()
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        searchRow
                        Divider()
                        filterBar
                        Divider()
                        list
                    }
                    .frame(width: Theme.listWidth)
                    Divider()
                    PreviewPane(model: model)
                        .frame(maxWidth: .infinity)
                }
                .background(Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? 0.44 : 0.48))
            }
            Divider()
            StatusBar(
                shown: model.items.count, total: model.totalCount, bytes: model.storageBytes,
                filtered: model.selectedAppId != nil || model.selectedPinboardId != nil
                    || !model.query.trimmingCharacters(in: .whitespaces).isEmpty,
                updateVersion: model.update?.badgeVersion,
                openUpdates: model.openUpdates,
                dismissUpdate: {
                    if let version = model.update?.badgeVersion {
                        model.update?.dismissBadge(for: version)
                    }
                },
                openSettings: model.openSettings)
        }
        .frame(minWidth: Theme.minWindowWidth, minHeight: Theme.minWindowHeight)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius)
                .strokeBorder(
                    Theme.border(scheme, contrast: contrast),
                    lineWidth: contrast == .increased ? 1 : 0.5
                )
        )
        .onModifierKeysChanged(mask: .command) { _, new in
            model.commandHeld = new.contains(.command)
        }
        .onAppear {
            searchFocused = true
        }
        .onDisappear { model.deactivate() }
        .onChange(of: model.focusRequests) { searchFocused = true }
    }

    private var showQuickFilters: Bool {
        model.query.isEmpty && model.selectedAppId == nil && model.selectedPinboardId == nil
    }

    private var filterBar: some View {
        Group {
            if showQuickFilters {
                quickFilterStrip
            } else {
                activeFilterSummary
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Theme.filterBarHeight)
    }

    private var activeFilterDescription: String {
        var parts: [String] = []
        if let boardId = model.selectedPinboardId,
            let board = model.pinboards.first(where: { $0.id == boardId })
        {
            parts.append(board.name)
        }
        if let appId = model.selectedAppId {
            let appName = model.apps.first(where: { $0.id == appId })?.name ?? appId
            parts.append(appName)
        }
        let trimmed = model.query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            parts.append(trimmed)
        }
        if parts.isEmpty {
            return String(localized: "Filtered", bundle: .module)
        }
        return parts.joined(separator: " · ")
    }

    private var activeFilterSummary: some View {
        HStack(spacing: 6) {
            Text(activeFilterDescription)
                .font(Theme.chipFont)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Button(String(localized: "Clear", bundle: .module)) {
                model.clearFilters()
                searchFocused = true
            }
            .font(Theme.chipFont)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .focusable(false)
            .pointer()
            .accessibilityLabel(String(localized: "Clear active filters", bundle: .module))
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
    }

    private var quickFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                quickPill(String(localized: "Code", bundle: .module), token: "type:code ")
                quickPill(String(localized: "Images · OCR", bundle: .module), token: "type:image ")
                quickPill(String(localized: "Colours", bundle: .module), token: "type:colour ")
                quickPill(String(localized: "Pinned", bundle: .module), token: "pinned: ")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
        }
    }

    private func quickPill(_ label: String, token: String) -> some View {
        Button {
            model.setQuickFilter(token)
        } label: {
            Text(label)
                .font(Theme.chipFont)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Theme.subtleFill(scheme, contrast: contrast))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            contrast == .increased ? Theme.chipBorder(scheme, contrast: contrast) : .clear,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .focusable(false)
        .pointer()
        .accessibilityLabel(String(localized: "Filter by \(label)", bundle: .module))
    }

    private var rail: some View {
        AppRail(model: model)
            .frame(width: Theme.railWidth)
            .frame(maxHeight: .infinity)
            .background(.thinMaterial)
            .gesture(WindowDragGesture())
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .accessibilityHidden(true)
            TextField("", text: $model.query)
                .textFieldStyle(.plain)
                .font(Theme.searchFont)
                .focused($searchFocused)
                .accessibilityLabel(String(localized: "Search clipboard history", bundle: .module))
                .background(alignment: .leading) {
                    if model.query.isEmpty { SearchHints() } else { ghostCompletion }
                }
                .onKeyPress(.tab) { model.acceptCompletion() ? .handled : .ignored }
                .onKeyPress(keys: [.downArrow], phases: .down) { press in
                    if press.modifiers.contains([.command, .option]), let boardId = model.selectedPinboardId {
                        model.movePinboard(boardId, by: 1)
                        return .handled
                    }
                    guard !press.modifiers.contains(.command), !press.modifiers.contains(.option),
                        !press.modifiers.contains(.control)
                    else { return .ignored }
                    model.moveSelection(by: 1)
                    return .handled
                }
                .onKeyPress(keys: [.upArrow], phases: .down) { press in
                    if press.modifiers.contains([.command, .option]), let boardId = model.selectedPinboardId {
                        model.movePinboard(boardId, by: -1)
                        return .handled
                    }
                    guard !press.modifiers.contains(.command), !press.modifiers.contains(.option),
                        !press.modifiers.contains(.control)
                    else { return .ignored }
                    model.moveSelection(by: -1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    if !model.query.isEmpty {
                        model.query = ""
                        return .handled
                    }
                    model.close()
                    return .handled
                }
                .onKeyPress(keys: [.return]) { press in
                    model.pasteSelected(plainText: press.modifiers.contains(.shift))
                    return .handled
                }
                .onKeyPress(keys: ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"], phases: .down) { press in
                    guard press.modifiers.contains(.command), let n = Int(String(press.key.character)) else {
                        return .ignored
                    }
                    if press.modifiers.contains(.option) {
                        if n == 0 {
                            model.selectApp(nil)
                            model.selectPinboard(nil)
                        } else {
                            model.selectPinboard(rank: n)
                        }
                        return .handled
                    }
                    guard n >= 1, n <= 9 else { return .ignored }
                    if press.modifiers.contains(.shift) {
                        model.toggleSelectedClipInPinboard(rank: n)
                    } else {
                        model.pasteRank(n)
                    }
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "[]"), phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    model.moveRailSelection(by: press.characters == "]" ? 1 : -1)
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "pP"), phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    model.togglePinSelected()
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "nN"), phases: .down) { press in
                    guard press.modifiers == .command else { return .ignored }
                    model.isCreatingPinboard = true
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "eE"), phases: .down) { press in
                    guard press.modifiers == .command,
                        let board = model.pinboards.first(where: { $0.id == model.selectedPinboardId })
                    else { return .ignored }
                    model.editingPinboard = board
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "rR"), phases: .down) { press in
                    guard press.modifiers.contains(.command), model.selectedItem?.isMasked == true else {
                        return .ignored
                    }
                    model.toggleRevealSelected()
                    return .handled
                }

            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .pointer()
                .accessibilityLabel(String(localized: "Clear search", bundle: .module))
            }
        }
        .padding(.horizontal, 13)
        .frame(height: Theme.searchHeight)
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

    @ViewBuilder private var ghostCompletion: some View {
        if let completion = model.completion {
            let suggested = "\(model.query)\(completion)"
            (Text(model.query).foregroundColor(.clear)
                + Text(completion).foregroundColor(Theme.secondary(scheme, contrast: contrast)))
                .font(Theme.searchFont)
                .lineLimit(1)
                .allowsHitTesting(false)
                .accessibilityLabel(
                    String(localized: "Suggestion: \(suggested). Press Tab to accept.", bundle: .module)
                )
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.items.isEmpty {
                    emptyState
                }
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        ClipRow(
                            item: item,
                            model: model,
                            isSelected: item.id == model.selectedId,
                            quickRank: model.commandHeld && index < 9 ? index + 1 : nil,
                            showLanguage: model.highlightCode
                        )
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
                let memberIds = Set(model.clipPinboardIds[item.id] ?? [])
                Menu(String(localized: "Pinboards", bundle: .module)) {
                    ForEach(model.pinboards) { board in
                        Button {
                            model.toggleClip(item.id, inPinboard: board.id)
                        } label: {
                            if memberIds.contains(board.id) {
                                Label(board.name, systemImage: "checkmark")
                            } else {
                                Text(board.name)
                            }
                        }
                    }
                }
            }
        }
        if !item.isMasked, let board = model.pinboards.first(where: { $0.id == model.selectedPinboardId }) {
            Button(String(localized: "Remove from “\(board.name)”", bundle: .module)) {
                model.toggleClip(item.id, inPinboard: board.id)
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
