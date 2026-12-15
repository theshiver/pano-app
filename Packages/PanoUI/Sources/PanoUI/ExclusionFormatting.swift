import Foundation
import PanoStore

/// Localized labels and kind-set helpers for exclusion UI controls.
enum ExclusionFormatting {
    static func pluralLabel(for kind: Clip.Kind) -> String {
        switch kind {
        case .text: return String(localized: "Text", bundle: .module)
        case .richtext: return String(localized: "Rich Text", bundle: .module)
        case .code: return String(localized: "Code", bundle: .module)
        case .url: return String(localized: "Links", bundle: .module)
        case .colour: return String(localized: "Colours", bundle: .module)
        case .image: return String(localized: "Images", bundle: .module)
        case .file: return String(localized: "Files", bundle: .module)
        }
    }

    static func scopeLabel(for kinds: Set<Clip.Kind>?) -> String {
        guard let kinds, !kinds.isEmpty else {
            return String(localized: "All types", bundle: .module)
        }
        let ordered = Clip.Kind.allCases.filter { kinds.contains($0) }
        if ordered.count <= 2 {
            return ordered.map(pluralLabel(for:)).joined(separator: ", ")
        }
        let countText = "\(ordered.count)"
        return String(localized: "\(countText) types", bundle: .module)
    }

    /// Toggles `kind` within an app's excluded kinds set. Switching from "All types" (`nil`)
    /// narrows to `[kind]`; removing the last selected kind or selecting every kind normalizes back
    /// to `nil` ("All types").
    static func toggledKinds(current: Set<Clip.Kind>?, toggling kind: Clip.Kind) -> Set<Clip.Kind>? {
        guard var next = current, !next.isEmpty else {
            return [kind]
        }
        if next.contains(kind) {
            next.remove(kind)
            return next.isEmpty ? nil : next
        }
        next.insert(kind)
        return next.count == Clip.Kind.allCases.count ? nil : next
    }
}
