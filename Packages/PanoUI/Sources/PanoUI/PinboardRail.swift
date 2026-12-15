import PanoStore
import SwiftUI

struct PinboardRail: View {
    @Bindable var model: PanelModel
    @State private var dropTarget: Int64?

    static let colours = ["#E6563D", "#2A6DF0", "#D97706", "#16A34A", "#7C3AED", "#0891B2", "#DB2777", "#6E6E73"]
    static let icons = ["pin", "briefcase", "star", "bolt", "heart", "folder", "tag", "book"]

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
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    if model.commandHeld {
                        shortcutBadge("⌘N")
                    }
                }
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .help(PanoUIL10n.string("rail.new_pinboard"))
            .accessibilityLabel(PanoUIL10n.string("rail.new_pinboard"))
            .accessibilityHint(PanoUIL10n.string("rail.new_pinboard.hint"))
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
                            .strokeBorder(ring, lineWidth: 1.75)
                    )
                    .scaleEffect(targeted ? 1.1 : 1)
                    .animation(.easeOut(duration: 0.12), value: targeted)
                if model.commandHeld, let rank {
                    shortcutBadge("⌘⇧\(rank)")
                }
            }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .pointer()
        .help(board.name)
        .accessibilityLabel(PanoUIL10n.format("rail.pinboard.label", board.name))
        .accessibilityHint(PanoUIL10n.format("rail.pinboard.hint", board.name))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .contextMenu {
            Button(PanoUIL10n.format("rail.pinboard.delete_context", board.name), role: .destructive) {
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
            Text(PanoUIL10n.format("rail.pinboard.delete_title", boardName))
                .font(Theme.rowContent.weight(.semibold))
            Text(PanoUIL10n.string("rail.pinboard.delete_message"))
                .font(Theme.rowMeta)
                .foregroundStyle(.secondary)
            HStack {
                Button(PanoUIL10n.string("rail.pinboard.cancel"), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .pointer()
                Spacer()
                Button(PanoUIL10n.string("rail.pinboard.delete_confirm"), role: .destructive, action: onConfirm)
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
    @State private var name = ""
    @State private var colour = PinboardRail.colours[0]
    @State private var icon = PinboardRail.icons[0]
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(PanoUIL10n.string("rail.pinboard.name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(submit)
            HStack(spacing: 6) {
                ForEach(PinboardRail.colours, id: \.self) { c in
                    Button {
                        colour = c
                    } label: {
                        Circle()
                            .fill(Color(hex: c) ?? .gray)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.primary, lineWidth: colour == c ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .pointer()
                    .accessibilityLabel("Colour \(c)")
                    .accessibilityAddTraits(colour == c ? [.isSelected] : [])
                }
            }
            HStack(spacing: 6) {
                ForEach(PinboardRail.icons, id: \.self) { i in
                    Button {
                        icon = i
                    } label: {
                        Image(systemName: i)
                            .frame(width: 22, height: 22)
                            .background(
                                icon == i ? Theme.accent.opacity(0.2) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                    }
                    .buttonStyle(.plain)
                    .pointer()
                    .accessibilityLabel("Icon \(i)")
                    .accessibilityAddTraits(icon == i ? [.isSelected] : [])
                }
            }
            HStack {
                Button(PanoUIL10n.string("rail.pinboard.cancel"), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .pointer()
                Spacer()
                Button(PanoUIL10n.string("rail.pinboard.create"), action: submit)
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
