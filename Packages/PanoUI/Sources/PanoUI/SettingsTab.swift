import Foundation

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general, history, privacy, about

    public var id: String { rawValue }

    public var label: String {
        localizedLabel()
    }

    func localizedLabel(bundle: Bundle = .module) -> String {
        switch self {
        case .general: return String(localized: "General", bundle: bundle)
        case .history: return String(localized: "History", bundle: bundle)
        case .privacy: return String(localized: "Privacy", bundle: bundle)
        case .about: return String(localized: "About", bundle: bundle)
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
