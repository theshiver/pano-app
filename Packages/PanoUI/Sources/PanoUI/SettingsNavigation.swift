import Foundation

@MainActor
@Observable
public final class SettingsNavigation {
    public var selectedTab: SettingsTab
    public private(set) var cleanupStatusMessage: String?
    private var cleanupStatusTask: Task<Void, Never>?

    public init(selectedTab: SettingsTab = .general) {
        self.selectedTab = selectedTab
    }

    public func showCleanupStatus(_ message: String, duration: Duration = .seconds(4)) {
        cleanupStatusTask?.cancel()
        cleanupStatusMessage = message
        PanoL10n.announceAccessibility(message)
        cleanupStatusTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.cleanupStatusMessage = nil
        }
    }
}
