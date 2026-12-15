import Foundation
import GRDB

/// An app Pano skips recording copies from (a privacy control). When `excludedKinds` is `nil` or
/// empty, every clip kind from the app is excluded; otherwise only matching kinds are skipped.
public struct ExcludedApp: Codable, Sendable, Identifiable, Equatable, FetchableRecord, PersistableRecord {
    public var bundleId: String
    public var displayName: String
    public var excludedKinds: Set<Clip.Kind>?

    public var id: String { bundleId }

    public init(bundleId: String, displayName: String, excludedKinds: Set<Clip.Kind>? = nil) {
        self.bundleId = bundleId
        self.displayName = displayName
        self.excludedKinds = Self.normalizedKinds(excludedKinds)
    }

    /// Returns true if clips of `kind` from this app should be excluded.
    public func excludes(_ kind: Clip.Kind) -> Bool {
        guard let excludedKinds, !excludedKinds.isEmpty else { return true }
        return excludedKinds.contains(kind)
    }

    public static let databaseTableName = "excluded_app"

    enum CodingKeys: String, CodingKey {
        case bundleId = "bundle_id"
        case displayName = "display_name"
        case excludedKinds = "excluded_kinds"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bundleId = try container.decode(String.self, forKey: .bundleId)
        displayName = try container.decode(String.self, forKey: .displayName)
        let rawKinds = try container.decodeIfPresent(String.self, forKey: .excludedKinds)
        excludedKinds = Self.decodeKinds(from: rawKinds)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bundleId, forKey: .bundleId)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(Self.encodeKinds(excludedKinds), forKey: .excludedKinds)
    }

    static func normalizedKinds(_ kinds: Set<Clip.Kind>?) -> Set<Clip.Kind>? {
        guard let kinds, !kinds.isEmpty else { return nil }
        return kinds
    }

    static func encodeKinds(_ kinds: Set<Clip.Kind>?) -> String? {
        guard let normalized = normalizedKinds(kinds) else { return nil }
        let sorted = normalized.map(\.rawValue).sorted()
        guard let data = try? JSONEncoder().encode(sorted) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decodeKinds(from json: String?) -> Set<Clip.Kind>? {
        guard let json, let data = json.data(using: .utf8),
            let rawValues = try? JSONDecoder().decode([String].self, from: data)
        else { return nil }
        let parsed = Set(rawValues.compactMap(Clip.Kind.init(rawValue:)))
        return parsed.isEmpty ? nil : parsed
    }
}
