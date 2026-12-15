import PanoStore
import SwiftUI

struct PinboardRail: View {
    struct ColourOption: Identifiable, Equatable, Sendable {
        let hex: String
        let name: String
        var id: String { hex }
        var accessibilityLabel: String { String(localized: "Colour \(name)", bundle: .module) }
    }

    struct IconOption: Identifiable, Equatable, Sendable {
        let symbol: String
        let name: String
        var id: String { symbol }
        var accessibilityLabel: String { String(localized: "Icon \(name)", bundle: .module) }
    }

    @Bindable var model: PanelModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTarget: Int64?

    nonisolated static let colours: [ColourOption] = [
        ColourOption(hex: "#E6563D", name: String(localized: "Coral", bundle: .module)),
        ColourOption(hex: "#2A6DF0", name: String(localized: "Blue", bundle: .module)),
        ColourOption(hex: "#D97706", name: String(localized: "Amber", bundle: .module)),
        ColourOption(hex: "#16A34A", name: String(localized: "Green", bundle: .module)),
        ColourOption(hex: "#7C3AED", name: String(localized: "Purple", bundle: .module)),
        ColourOption(hex: "#0891B2", name: String(localized: "Teal", bundle: .module)),
        ColourOption(hex: "#DB2777", name: String(localized: "Pink", bundle: .module)),
        ColourOption(hex: "#6E6E73", name: String(localized: "Slate", bundle: .module)),
    ]

    nonisolated static let icons: [IconOption] = [
        IconOption(symbol: "pin", name: String(localized: "Pin", bundle: .module)),
        IconOption(symbol: "briefcase", name: String(localized: "Briefcase", bundle: .module)),
        IconOption(symbol: "star", name: String(localized: "Star", bundle: .module)),
        IconOption(symbol: "bolt", name: String(localized: "Lightning bolt", bundle: .module)),
        IconOption(symbol: "heart", name: String(localized: "Heart", bundle: .module)),
        IconOption(symbol: "folder", name: String(localized: "Folder", bundle: .module)),
        IconOption(symbol: "tag", name: String(localized: "Tag", bundle: .module)),
        IconOption(symbol: "book", name: String(localized: "Book", bundle: .module)),
    ]

    var body: some View {
        VStack(spacing: 8) {
            Divider().padding(.horizontal, 12)
            ForEach(Array(model.pinboards.enumerated()), id: \.element.id) { index, board in
                boardButton(board, rank: index < 9 ? index + 1 : nil)
            }
            Button {
                model.openNewPinboard()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 30)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Theme.border(scheme, contrast: contrast), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    if model.commandHeld {
                        shortcutBadge("⌘N")
                    }
                }
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .help(String(localized: "New pinboard", bundle: .module))
            .accessibilityLabel(String(localized: "New pinboard", bundle: .module))
            .accessibilityHint(String(localized: "Create a new pinboard. Shortcut: Command-N.", bundle: .module))
            .popover(isPresented: $model.isNewPinboardPresented) {
                NewPinboardForm(
                    onCreate: { name, colour, icon in
                        model.createPinboard(name: name, colour: colour, icon: icon)
                        model.isNewPinboardPresented = false
                        model.requestSearchFocus()
                    },
                    onCancel: {
                        model.isNewPinboardPresented = false
                        model.requestSearchFocus()
                    }
                )
            }
            .onChange(of: model.isNewPinboardPresented) { _, presented in
                if !presented { model.requestSearchFocus() }
            }
        }
    }

    private func boardButton(_ board: Pinboard, rank: Int?) -> some View {
        let selected = model.selectedPinboardId == board.id
        let targeted = dropTarget == board.id
        let ring: Color = selected || targeted ? Theme.accent : .clear
        let fill: Color = Color(hex: board.colour) ?? Color.gray
        let deletePopover = Binding<Bool>(
            get: { model.pendingDeletePinboard?.id == board.id },
            set: { presented in
                if !presented, model.pendingDeletePinboard?.id == board.id {
                    model.cancelDeletePendingPinboard()
                }
            }
        )
        return Button {
            model.selectPinboard(board.id)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: board.icon ?? "pin")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 30, height: 30)
                    .background(fill, in: RoundedRectangle(cornerRadius: 8))
                    .padding(2)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(ring, lineWidth: Theme.selectionLineWidth(contrast))
                    )
                    .scaleEffect(!reduceMotion && targeted ? 1.1 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: targeted)
                if model.commandHeld, let rank {
                    shortcutBadge("⌘⇧\(rank)")
                }
            }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .pointer()
        .help(board.name)
        .accessibilityLabel(String(localized: "Pinboard \(board.name)", bundle: .module))
        .accessibilityHint(boardAccessibilityHint(for: board.name))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .contextMenu {
            Button(String(localized: "Delete “\(board.name)”", bundle: .module), role: .destructive) {
                model.deletePinboard(board.id)
            }
        }
        .popover(isPresented: deletePopover) {
            DeletePinboardConfirmation(
                boardName: board.name,
                onConfirm: { model.confirmDeletePendingPinboard() },
                onCancel: { model.cancelDeletePendingPinboard() }
            )
        }
        .dropDestination(for: ClipDrag.self) { drags, _ in
            for drag in drags { model.addClip(drag.id, toPinboard: board.id) }
            return !drags.isEmpty
        } isTargeted: { over in
            dropTarget = over ? board.id : (dropTarget == board.id ? nil : dropTarget)
        }
    }

    private func boardAccessibilityHint(for name: String) -> String {
        String(
            localized:
                "Filter by pinboard \(name). Cycle with Command-[ and Command-], or delete with Command-Shift-Delete.",
            bundle: .module
        )
    }

    private func shortcutBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.accent.opacity(0.12)))
            .accessibilityHidden(true)
    }
}

private struct DeletePinboardConfirmation: View {
    let boardName: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Delete “\(boardName)”?", bundle: .module))
                .font(Theme.rowContent.weight(.semibold))
            Text(String(localized: "Clips stay in your clipboard history.", bundle: .module))
                .font(Theme.rowMeta)
                .foregroundStyle(.secondary)
            HStack {
                Button(String(localized: "Cancel", bundle: .module), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .pointer()
                Spacer()
                Button(String(localized: "Delete", bundle: .module), role: .destructive, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
                    .pointer()
            }
        }
        .padding(12)
        .frame(width: 240)
    }
}

private struct NewPinboardForm: View {
    let onCreate: (String, String, String) -> Void
    let onCancel: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var name = ""
    @State private var colour = PinboardRail.colours[0].hex
    @State private var icon = PinboardRail.icons[0].symbol
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(String(localized: "Name", bundle: .module), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(submit)
            HStack(spacing: 6) {
                ForEach(PinboardRail.colours) { option in
                    Button {
                        colour = option.hex
                    } label: {
                        Circle()
                            .fill(Color(hex: option.hex) ?? .gray)
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        colour == option.hex
                                            ? Color.primary
                                            : (contrast == .increased
                                                ? Theme.border(scheme, contrast: contrast) : .clear),
                                        lineWidth: colour == option.hex ? 2 : 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .pointer()
                    .accessibilityLabel(option.accessibilityLabel)
                    .accessibilityAddTraits(colour == option.hex ? [.isSelected] : [])
                }
            }
            HStack(spacing: 6) {
                ForEach(PinboardRail.icons) { option in
                    Button {
                        icon = option.symbol
                    } label: {
                        Image(systemName: option.symbol)
                            .frame(width: 22, height: 22)
                            .background(
                                icon == option.symbol
                                    ? Theme.selectionFill(scheme, contrast: contrast)
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(
                                        icon == option.symbol ? Theme.selectionBorder(contrast) : .clear,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .pointer()
                    .accessibilityLabel(option.accessibilityLabel)
                    .accessibilityAddTraits(icon == option.symbol ? [.isSelected] : [])
                }
            }
            HStack {
                Button(String(localized: "Cancel", bundle: .module), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .pointer()
                Spacer()
                Button(String(localized: "Create", bundle: .module), action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .pointer()
            }
        }
        .padding(12)
        .frame(width: 248)
        .task { nameFocused = true }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed, colour, icon)
    }
}
