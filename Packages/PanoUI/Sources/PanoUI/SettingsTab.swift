import Foundation

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general, history, privacy, about

    public var id: String { rawValue }

    public var label: String {
        localizedLabel()
    }

    func localizedLabel(locale: Locale = .current) -> String {
        switch self {
        case .general: return String(localized: "General", bundle: .module, locale: locale)
        case .history: return String(localized: "History", bundle: .module, locale: locale)
        case .privacy: return String(localized: "Privacy", bundle: .module, locale: locale)
        case .about: return String(localized: "About", bundle: .module, locale: locale)
        }
    }

    public var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .history: return "clock.arrow.circlepath"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}
