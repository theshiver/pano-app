import Foundation
import PanoStore

/// Backs the "Excluded apps" section of Settings. The lists are loaded by the app target,
/// and add/remove/update/restore are injected closures the app implements (picking apps, writing
/// to the store, updating the capture engine), so PanoUI stays free of AppKit and store wiring.
@MainActor
@Observable
public final class ExclusionModel {
    public var apps: [ExcludedApp] = []
    public var runningApps: [ExclusionAppCandidate] = []
    public var recentApps: [ExclusionAppCandidate] = []
    private let onAdd: () -> Void
    private let onAddApp: (String, String) -> Void
    private let onRemove: (String) -> Void
    private let onUpdateKinds: (String, Set<Clip.Kind>?) -> Void
    private let onRestoreDefaults: () -> Void

    public init(
        onAdd: @escaping () -> Void,
        onAddApp: @escaping (String, String) -> Void = { _, _ in },
        onRemove: @escaping (String) -> Void,
        onUpdateKinds: @escaping (String, Set<Clip.Kind>?) -> Void = { _, _ in },
        onRestoreDefaults: @escaping () -> Void = {}
    ) {
        self.onAdd = onAdd
        self.onAddApp = onAddApp
        self.onRemove = onRemove
        self.onUpdateKinds = onUpdateKinds
        self.onRestoreDefaults = onRestoreDefaults
    }

    public func add() { onAdd() }
    public func addApp(bundleId: String, displayName: String) { onAddApp(bundleId, displayName) }
    public func remove(_ bundleId: String) { onRemove(bundleId) }
    public func updateKinds(bundleId: String, kinds: Set<Clip.Kind>?) { onUpdateKinds(bundleId, kinds) }
    public func restoreDefaults() { onRestoreDefaults() }
}
