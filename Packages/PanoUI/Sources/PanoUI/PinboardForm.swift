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

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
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
            _colour = State(initialValue: PinboardRail.colours[0].hex)
            _icon = State(initialValue: PinboardRail.icons[0].symbol)
        case .edit(let board):
            _name = State(initialValue: board.name)
            _colour = State(initialValue: board.colour)
            _icon = State(initialValue: board.icon ?? PinboardRail.icons[0].symbol)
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
