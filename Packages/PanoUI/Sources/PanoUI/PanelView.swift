import AppKit
import PanoCore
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
                        if model.isCapturePaused {
                            pausedBanner
                            Divider()
                        }
                        if model.pasteboardAccess == .alwaysDeny, !model.items.isEmpty {
                            accessDeniedBanner
                            Divider()
                        } else if model.pasteboardAccess == .ask, !model.pasteboardAskBannerDismissed {
                            askAccessBanner
                            Divider()
                        }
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
                .onKeyPress(.downArrow) {
                    model.moveSelection(by: 1); return .handled
                }
                .onKeyPress(.upArrow) {
                    model.moveSelection(by: -1); return .handled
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
                .onKeyPress(characters: .decimalDigits, phases: .down) { press in
                    guard press.modifiers.contains(.command), let n = Int(press.characters), n >= 1, n <= 9 else {
                        return .ignored
                    }
                    if press.modifiers.contains(.shift) {
                        model.toggleSelectedClipInPinboard(rank: n)
                    } else {
                        model.pasteRank(n)
                    }
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "[]"), phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    model.moveAppSelection(by: press.characters == "]" ? 1 : -1)
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "pP"), phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    model.togglePinSelected()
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

    private var pausedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(String(localized: "Capture is paused", bundle: .module))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(String(localized: "Resume", bundle: .module)) {
                model.resumeCapture()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .pointer()
            .accessibilityLabel(String(localized: "Resume clipboard capture", bundle: .module))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(scheme == .dark ? 0.14 : 0.10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Capture is paused", bundle: .module))
    }

    private var askAccessBanner: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.brandAccent)
                .accessibilityHidden(true)
            Text(
                String(
                    localized: "macOS asks before reading the clipboard. Allow Pano in System Settings.",
                    bundle: .module
                )
            )
            .font(.system(size: 11))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(String(localized: "Open System Settings", bundle: .module)) {
                model.openPasteboardSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .pointer()
            .accessibilityLabel(String(localized: "Open System Settings for clipboard access", bundle: .module))
            Button {
                model.dismissAskBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .accessibilityLabel(String(localized: "Dismiss clipboard access banner", bundle: .module))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.warmSand.opacity(scheme == .dark ? 0.10 : 0.42))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            String(
                localized: "Clipboard access requires confirmation in System Settings",
                bundle: .module
            )
        )
    }

    private var accessDeniedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.slash.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(String(localized: "Clipboard access is turned off", bundle: .module))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(String(localized: "Open System Settings", bundle: .module)) {
                model.openPasteboardSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .pointer()
            .accessibilityLabel(String(localized: "Open System Settings for clipboard access", bundle: .module))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(scheme == .dark ? 0.14 : 0.10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Clipboard access is turned off", bundle: .module))
    }

    @ViewBuilder private var emptyState: some View {
        let searching =
            !model.query.trimmingCharacters(in: .whitespaces).isEmpty || model.selectedAppId != nil
        let board = model.pinboards.first { $0.id == model.selectedPinboardId }
        if !searching, board == nil, model.pasteboardAccess == .alwaysDeny {
            VStack(spacing: 8) {
                Image(systemName: "hand.raised.slash")
                    .font(.system(size: 22))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(String(localized: "Clipboard access is turned off", bundle: .module))
                    .font(Theme.rowContent.weight(.medium))
                    .foregroundStyle(.primary)
                Text(
                    String(
                        localized: "Allow Pano to read the clipboard in System Settings → Privacy & Security.",
                        bundle: .module
                    )
                )
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                Button(String(localized: "Open System Settings", bundle: .module)) {
                    model.openPasteboardSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(Theme.accent)
                .pointer()
                .padding(.top, 4)
                .accessibilityLabel(String(localized: "Open System Settings for clipboard access", bundle: .module))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 52)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Clipboard access is turned off", bundle: .module))
        } else {
            VStack(spacing: 6) {
                Image(
                    systemName: board != nil
                        ? (board?.icon ?? "pin") : searching ? "magnifyingglass" : "doc.on.clipboard"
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
}
