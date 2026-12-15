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
                boardButton(board, index: index)
            }
            Button {
                model.isCreatingPinboard = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .help(String(localized: "New pinboard", bundle: .module))
            .accessibilityLabel(String(localized: "New pinboard", bundle: .module))
            .popover(isPresented: $model.isCreatingPinboard) {
                PinboardForm(
                    mode: .create,
                    onSubmit: { name, colour, icon in
                        model.createPinboard(name: name, colour: colour, icon: icon)
                        model.isCreatingPinboard = false
                    },
                    onCancel: { model.isCreatingPinboard = false }
                )
            }
        }
        .onChange(of: model.isCreatingPinboard) { old, new in
            if old && !new { model.requestSearchFocus() }
        }
        .onChange(of: model.editingPinboard) { old, new in
            if old != nil && new == nil { model.requestSearchFocus() }
        }
    }

    private func editBinding(for board: Pinboard) -> Binding<Bool> {
        Binding(
            get: { model.editingPinboard?.id == board.id },
            set: { presented in
                if !presented && model.editingPinboard?.id == board.id {
                    model.editingPinboard = nil
                }
            }
        )
    }

    private func handleDrop(_ items: [PinboardDropItem], onto target: Pinboard) -> Bool {
        var handled = false
        for item in items {
            switch item {
            case .clip(let drag):
                model.addClip(drag.id, toPinboard: target.id)
                handled = true
            case .pinboard(let drag):
                guard drag.id != target.id else { continue }
                var ordered = model.pinboards.map(\.id)
                guard let from = ordered.firstIndex(of: drag.id), let to = ordered.firstIndex(of: target.id) else {
                    continue
                }
                let moved = ordered.remove(at: from)
                ordered.insert(moved, at: to)
                model.reorderPinboards(orderedIds: ordered)
                handled = true
            }
        }
        return handled
    }

    private func boardButton(_ board: Pinboard, index: Int) -> some View {
        let selected = model.selectedPinboardId == board.id
        let targeted = dropTarget == board.id
        let ring: Color = selected || targeted ? Theme.accent : .clear
        let fill: Color = Color(hex: board.colour) ?? Color.gray
        return Button {
            model.selectPinboard(board.id)
        } label: {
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
        }
        .buttonStyle(.plain)
        .focusable(false)
        .pointer()
        .help(board.name)
        .accessibilityLabel(String(localized: "Pinboard \(board.name)", bundle: .module))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .draggable(PinboardDrag(id: board.id))
        .popover(isPresented: editBinding(for: board)) {
            PinboardForm(
                mode: .edit(board),
                onSubmit: { name, colour, icon in
                    model.updatePinboard(id: board.id, name: name, colour: colour, icon: icon)
                    model.editingPinboard = nil
                },
                onCancel: { model.editingPinboard = nil }
            )
        }
        .contextMenu {
            Button(String(localized: "Edit…", bundle: .module)) {
                model.editingPinboard = board
            }
            Button(String(localized: "Move Up", bundle: .module)) {
                model.movePinboard(board.id, by: -1)
            }
            .disabled(index == 0)
            Button(String(localized: "Move Down", bundle: .module)) {
                model.movePinboard(board.id, by: 1)
            }
            .disabled(index == model.pinboards.count - 1)
            Divider()
            Button(String(localized: "Delete “\(board.name)”", bundle: .module), role: .destructive) {
                model.deletePinboard(board.id)
            }
        }
        .dropDestination(for: PinboardDropItem.self) { items, _ in
            handleDrop(items, onto: board)
        } isTargeted: { over in
            dropTarget = over ? board.id : (dropTarget == board.id ? nil : dropTarget)
        }
    }
}
