import Foundation
import PanoStore

/// Backs the "Excluded apps" section of Settings. The lists are loaded by the app target,
/// and add/remove/update/restore are injected closures the app implements (picking apps, writing
/// to the store, updating the capture engine), so PanoUI stays free of AppKit and store wiring.
@MainActor
@Observable
public final class ExclusionModel {
    public struct RunningApp: Sendable, Identifiable, Equatable, Hashable {
        public let bundleId: String
        public let displayName: String

        public var id: String { bundleId }

        public init(bundleId: String, displayName: String) {
            self.bundleId = bundleId
            self.displayName = displayName
        }
    }

    public var apps: [ExcludedApp] = []
    public var runningApps: [RunningApp] = []
    public var recentApps: [RunningApp] = []
    public var feedbackMessage: String?

    private let onAdd: () -> Void
    private let onAddRunningApp: (RunningApp) -> Void
    private let onUpdateKinds: (String, Set<Clip.Kind>?) -> Void
    private let onRemove: (String) -> Void
    private let onRefreshRunningApps: () -> Void
    private let onRestoreDefaults: () -> Void

    public init(
        onAdd: @escaping () -> Void,
        onAddRunningApp: @escaping (RunningApp) -> Void = { _ in },
        onUpdateKinds: @escaping (String, Set<Clip.Kind>?) -> Void = { _, _ in },
        onRemove: @escaping (String) -> Void,
        onRefreshRunningApps: @escaping () -> Void = {},
        onRestoreDefaults: @escaping () -> Void = {}
    ) {
        self.onAdd = onAdd
        self.onAddRunningApp = onAddRunningApp
        self.onUpdateKinds = onUpdateKinds
        self.onRemove = onRemove
        self.onRefreshRunningApps = onRefreshRunningApps
        self.onRestoreDefaults = onRestoreDefaults
    }

    public func add() { onAdd() }
    public func addRunningApp(_ app: RunningApp) { onAddRunningApp(app) }
    public func updateKinds(for bundleId: String, kinds: Set<Clip.Kind>?) { onUpdateKinds(bundleId, kinds) }
    public func remove(_ bundleId: String) { onRemove(bundleId) }
    public func refreshRunningApps() { onRefreshRunningApps() }
    public func restoreDefaults() { onRestoreDefaults() }
}
