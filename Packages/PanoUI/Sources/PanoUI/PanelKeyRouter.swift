import AppKit
import Carbon.HIToolbox

/// Window-level keyboard shortcut router for the Pano panel.
///
/// Invoked from `PanelController`'s local `NSEvent` monitor so shortcuts remain active even when
/// focus moves to selectable preview text, while keeping native text editing (`⌘C`, arrows, etc.)
/// and open popovers (`NewPinboardForm`, delete confirmation) working normally.
@MainActor
public struct PanelKeyRouter {
    public struct KeyInput: Equatable {
        public var keyCode: UInt16
        public var modifiers: NSEvent.ModifierFlags
        public var charactersIgnoringModifiers: String?
        public var hasExternalPopover: Bool

        public init(
            keyCode: UInt16,
            modifiers: NSEvent.ModifierFlags = [],
            charactersIgnoringModifiers: String? = nil,
            hasExternalPopover: Bool = false
        ) {
            self.keyCode = keyCode
            self.modifiers = modifiers
            self.charactersIgnoringModifiers = charactersIgnoringModifiers
            self.hasExternalPopover = hasExternalPopover
        }
    }

    public init() {}

    public func handle(_ event: NSEvent, model: PanelModel, window: NSWindow) -> Bool {
        let isPanelOrChild =
            event.window == nil
            || event.window === window
            || (window.childWindows?.contains(where: { $0 === event.window }) ?? false)
        guard isPanelOrChild else { return false }

        let hasChildWindow = !(window.childWindows?.isEmpty ?? true)
        let input = KeyInput(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            hasExternalPopover: hasChildWindow && !model.hasOpenPopover
        )
        return handle(input, model: model)
    }

    public func handle(_ input: KeyInput, model: PanelModel) -> Bool {
        let modifiers = input.modifiers.intersection([.command, .shift, .option, .control])
        let key = Int(input.keyCode)
        let char = input.charactersIgnoringModifiers?.lowercased()

        // Layered Escape handles model-owned popovers first; external child popovers pass through.
        if key == kVK_Escape, modifiers.isEmpty {
            if input.hasExternalPopover { return false }
            model.handleEscape()
            return true
        }

        // Bypass all other shortcuts while a popover is open so form typing and popover Return work.
        if model.hasOpenPopover || input.hasExternalPopover {
            return false
        }

        // Plain Tab accepts search completion if one is available.
        if key == kVK_Tab, modifiers.isEmpty {
            return model.acceptCompletion()
        }

        // List navigation (↑/↓) and colour format navigation (⌥↑/⌥↓).
        if key == kVK_DownArrow {
            if modifiers.isEmpty {
                model.moveSelection(by: 1)
                return true
            }
            if modifiers == .option {
                return model.moveColourFormatSelection(by: 1)
            }
            return false
        }
        if key == kVK_UpArrow {
            if modifiers.isEmpty {
                model.moveSelection(by: -1)
                return true
            }
            if modifiers == .option {
                return model.moveColourFormatSelection(by: -1)
            }
            return false
        }

        // Return / Shift-Return copies/pastes selected item (or active colour format / transform).
        if key == kVK_Return || key == kVK_ANSI_KeypadEnter {
            if modifiers.isEmpty {
                model.pasteSelected(plainText: false)
                return true
            }
            if modifiers == .shift {
                model.pasteSelected(plainText: true)
                return true
            }
            return false
        }

        // Delete clip (⌘⌫) or request pinboard deletion (⌘⇧⌫).
        if key == kVK_Delete || key == kVK_ForwardDelete {
            if modifiers == [.command, .shift] {
                return model.requestDeleteSelectedPinboard()
            }
            if modifiers == .command {
                model.deleteSelected()
                return true
            }
            return false
        }

        // Digit shortcuts: ⌘1–9 quick paste, ⌘⇧1–9 toggle pinboard, ⌥1–5 copy colour format.
        if let rank = Self.digitRank(keyCode: key, charactersIgnoringModifiers: char) {
            if modifiers == .command {
                model.pasteRank(rank)
                return true
            }
            if modifiers == [.command, .shift] {
                model.toggleSelectedClipInPinboard(rank: rank)
                return true
            }
            if modifiers == .option, rank <= 5 {
                return model.pasteColourFormat(rank: rank)
            }
            return false
        }

        // Command-only shortcuts (never intercepts ⌘C, ⌘V, ⌘X, ⌘A, ⌘Z).
        if modifiers == .command {
            if key == kVK_ANSI_Comma || char == "," {
                model.openSettings()
                return true
            }
            if key == kVK_ANSI_LeftBracket || char == "[" {
                model.moveRailSelection(by: -1)
                return true
            }
            if key == kVK_ANSI_RightBracket || char == "]" {
                model.moveRailSelection(by: 1)
                return true
            }
            if key == kVK_ANSI_P || char == "p" {
                model.togglePinSelected()
                return true
            }
            if key == kVK_ANSI_R || char == "r" {
                guard model.selectedItem?.isMasked == true else { return false }
                model.toggleRevealSelected()
                return true
            }
            if key == kVK_ANSI_L || char == "l" {
                model.requestSearchFocus()
                return true
            }
            if key == kVK_ANSI_N || char == "n" {
                model.openNewPinboard()
                return true
            }
            if key == kVK_ANSI_T || char == "t" {
                return model.cycleTransform()
            }
            return false
        }

        // Command-Shift shortcuts for code syntax highlighting and image OCR.
        if modifiers == [.command, .shift] {
            if key == kVK_ANSI_H || char == "h" {
                return model.toggleHighlightIfApplicable()
            }
            if key == kVK_ANSI_O || char == "o" {
                return model.toggleOCRIfApplicable()
            }
            return false
        }

        return false
    }

    private static func digitRank(keyCode: Int, charactersIgnoringModifiers: String?) -> Int? {
        switch keyCode {
        case kVK_ANSI_1: return 1
        case kVK_ANSI_2: return 2
        case kVK_ANSI_3: return 3
        case kVK_ANSI_4: return 4
        case kVK_ANSI_5: return 5
        case kVK_ANSI_6: return 6
        case kVK_ANSI_7: return 7
        case kVK_ANSI_8: return 8
        case kVK_ANSI_9: return 9
        default:
            if let char = charactersIgnoringModifiers, let value = Int(char), (1...9).contains(value) {
                return value
            }
            return nil
        }
    }
}
