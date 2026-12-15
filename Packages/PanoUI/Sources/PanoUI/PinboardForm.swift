import PanoStore
import SwiftUI

struct PinboardForm: View {
    enum Mode {
        case create
        case edit(Pinboard)
    }

    let mode: Mode
    let onSubmit: (String, String, String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var colour: String
    @State private var icon: String
    @FocusState private var nameFocused: Bool

    init(mode: Mode, onSubmit: @escaping (String, String, String) -> Void, onCancel: @escaping () -> Void) {
        self.mode = mode
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        switch mode {
        case .create:
            _name = State(initialValue: "")
            _colour = State(initialValue: PinboardRail.colours[0])
            _icon = State(initialValue: PinboardRail.icons[0])
        case .edit(let board):
            _name = State(initialValue: board.name)
            _colour = State(initialValue: board.colour)
            _icon = State(initialValue: board.icon ?? PinboardRail.icons[0])
        }
    }

    private var submitLabel: String {
        switch mode {
        case .create: return String(localized: "Create", bundle: .module)
        case .edit: return String(localized: "Save", bundle: .module)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(String(localized: "Name", bundle: .module), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .accessibilityLabel(String(localized: "Pinboard name", bundle: .module))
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
                    .accessibilityLabel(String(localized: "Colour \(c)", bundle: .module))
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
                    .accessibilityLabel(String(localized: "Icon \(i)", bundle: .module))
                    .accessibilityAddTraits(icon == i ? [.isSelected] : [])
                }
            }
            HStack {
                Button(String(localized: "Cancel", bundle: .module), role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .pointer()
                Spacer()
                Button(submitLabel, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .pointer()
            }
        }
        .padding(12)
        .frame(width: 248)
        .onAppear { nameFocused = true }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed, colour, icon)
    }
}
