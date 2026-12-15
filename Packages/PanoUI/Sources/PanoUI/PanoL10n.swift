import AppKit
import Foundation

/// Localised strings and VoiceOver announcement helpers backed by `PanoUI`'s resource bundle.
public enum PanoL10n {
    public static var bundle: Bundle { Bundle.module }

    public static func string(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ args: any CVarArg...) -> String {
        String(format: string(key), locale: Locale.current, arguments: args)
    }

    public static func deletePinboardTitle(name: String) -> String {
        format("alert.deletePinboard.title", name)
    }

    public static func clearRecentTitle(seconds: TimeInterval) -> String {
        if Int(seconds) == 900 {
            return string("alert.clearRecent15m.title")
        }
        if Int(seconds) == 3600 {
            return string("alert.clearRecent1h.title")
        }
        return string("alert.clearRecent.title")
    }

    public static func clearRecentMessage(count: Int) -> String {
        if count == 1 {
            return string("alert.clearRecent.message.one")
        }
        return format("alert.clearRecent.message.many", count)
    }

    public static func removedClipsMessage(count: Int) -> String {
        switch count {
        case 0:
            return string("status.removed.zero")
        case 1:
            return string("status.removed.one")
        default:
            return format("status.removed.many", count)
        }
    }

    public static func backupFailedMessage(_ detail: String) -> String {
        format("storeError.backupFailed", detail)
    }

    @MainActor
    public static func announceAccessibility(_ message: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}
