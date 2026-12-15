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
                boardButton(board, index: index)
            }
            Button {
                model.isCreatingPinboard = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 30)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Theme.border(scheme, contrast: contrast), lineWidth: 1)
                    )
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
                        .strokeBorder(ring, lineWidth: Theme.selectionLineWidth(contrast))
                )
                .scaleEffect(!reduceMotion && targeted ? 1.1 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: targeted)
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
