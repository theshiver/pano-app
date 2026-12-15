import Foundation
import PanoStore

/// Localized copy and remaining-retention formatting for masked sensitive clips.
enum MaskedCopy {
    static func hiddenLabel(bundle: Bundle = .module) -> String {
        localized("masked.meta.hidden", fallback: "hidden", bundle: bundle)
    }

    static func remainingExpiry(
        until expiresAt: Date?, now: Date = Date(), bundle: Bundle = .module
    ) -> String? {
        guard let expiresAt else { return nil }
        let remaining = expiresAt.timeIntervalSince(now)
        if remaining <= 0 {
            return localized("masked.expiry.soon", fallback: "expiring soon", bundle: bundle)
        }
        let seconds = Int(remaining)
        switch seconds {
        case ..<60:
            return localized("masked.expiry.less_than_minute", fallback: "<1m left", bundle: bundle)
        case ..<3600:
            let format = localized("masked.expiry.minutes", fallback: "%@m left", bundle: bundle)
            return String(format: format, "\(seconds / 60)")
        case ..<86400:
            let format = localized("masked.expiry.hours", fallback: "%@h left", bundle: bundle)
            return String(format: format, "\(seconds / 3600)")
        default:
            let format = localized("masked.expiry.days", fallback: "%@d left", bundle: bundle)
            return String(format: format, "\(seconds / 86400)")
        }
    }

    static func rowMetadataParts(
        for item: ClipListItem, now: Date = Date(), bundle: Bundle = .module
    ) -> [String] {
        guard item.isMasked else { return [] }
        var parts = [hiddenLabel(bundle: bundle)]
        if !item.isPinned, let expiry = remainingExpiry(until: item.expiresAt, now: now, bundle: bundle) {
            parts.append(expiry)
        }
        return parts
    }

    static func previewTitle(for sensitivity: Clip.Sensitivity, bundle: Bundle = .module) -> String {
        switch sensitivity {
        case .financial:
            return localized("masked.preview.title.financial", fallback: "Hidden financial data", bundle: bundle)
        case .secret, .none:
            return localized("masked.preview.title.secret", fallback: "Hidden secret", bundle: bundle)
        }
    }

    static func previewBody(
        for item: ClipListItem, now: Date = Date(), bundle: Bundle = .module
    ) -> String {
        if item.isPinned {
            return localized(
                "masked.preview.body.pinned",
                fallback: "Stored locally on this Mac. Pinned clips stay until you unpin or delete them.",
                bundle: bundle
            )
        }
        if let expiry = remainingExpiry(until: item.expiresAt, now: now, bundle: bundle) {
            let format = localized(
                "masked.preview.body.expiry",
                fallback: "Stored locally on this Mac until auto-deletion (%@).",
                bundle: bundle
            )
            return String(format: format, expiry)
        }
        return localized(
            "masked.preview.body.generic",
            fallback: "Stored locally on this Mac until auto-deletion.",
            bundle: bundle
        )
    }

    static func revealTitle(bundle: Bundle = .module) -> String {
        localized("masked.action.reveal", fallback: "Reveal", bundle: bundle)
    }

    static func hideTitle(bundle: Bundle = .module) -> String {
        localized("masked.action.hide", fallback: "Hide", bundle: bundle)
    }

    static func revealAccessibilityLabel(for sensitivity: Clip.Sensitivity, bundle: Bundle = .module) -> String {
        switch sensitivity {
        case .financial:
            return localized("masked.a11y.reveal.financial", fallback: "Reveal hidden financial data", bundle: bundle)
        case .secret, .none:
            return localized("masked.a11y.reveal.secret", fallback: "Reveal hidden secret", bundle: bundle)
        }
    }

    static func hideAccessibilityLabel(for sensitivity: Clip.Sensitivity, bundle: Bundle = .module) -> String {
        switch sensitivity {
        case .financial:
            return localized("masked.a11y.hide.financial", fallback: "Hide revealed financial data", bundle: bundle)
        case .secret, .none:
            return localized("masked.a11y.hide.secret", fallback: "Hide revealed secret", bundle: bundle)
        }
    }

    static func footerHint(
        isRevealed: Bool,
        hasActiveTransform: Bool,
        inPinboard: Bool,
        autoPasteActive: Bool,
        bundle: Bundle = .module
    ) -> String {
        let verb = localized(
            autoPasteActive ? "masked.footer.verb.paste" : "masked.footer.verb.copy",
            fallback: autoPasteActive ? "paste" : "copy",
            bundle: bundle
        )
        if !isRevealed {
            let key = inPinboard ? "masked.footer.hidden.board" : "masked.footer.hidden.delete"
            let fallback =
                inPinboard
                ? "⏎ %@ · ⌘R reveal · ⌘P pin · ⌘⌫ remove from board"
                : "⏎ %@ · ⌘R reveal · ⌘P pin · ⌘⌫ delete"
            return String(format: localized(key, fallback: fallback, bundle: bundle), verb)
        }
        if hasActiveTransform {
            let format = localized(
                "masked.footer.revealed.transformed",
                fallback: "⏎ %@ transformed · ⇧⏎ raw · ⌘R hide · ⌘P pin",
                bundle: bundle
            )
            return String(format: format, verb)
        }
        let key = inPinboard ? "masked.footer.revealed.board" : "masked.footer.revealed.delete"
        let fallback =
            inPinboard
            ? "⏎ %@ · ⌘R hide · ⌘P pin · ⌘⌫ remove from board"
            : "⏎ %@ · ⌘R hide · ⌘P pin · ⌘⌫ delete"
        return String(format: localized(key, fallback: fallback, bundle: bundle), verb)
    }

    private static func localized(_ key: String, fallback: String, bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: fallback, table: nil)
    }
}
