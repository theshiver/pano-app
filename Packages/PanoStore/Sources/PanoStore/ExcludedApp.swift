import Foundation
import GRDB

/// An app Pano skips recording copies from (a privacy control). `excludedKinds` stores specific
/// clip kinds to ignore as a sorted JSON array in `excluded_kinds`; `nil` (SQL `NULL`) or an empty
/// array means every kind is excluded (docs/03-data-model.md).
public struct ExcludedApp: Codable, Sendable, Equatable, Hashable, Identifiable, FetchableRecord, PersistableRecord {
    public var bundleId: String
    public var displayName: String
    public var excludedKinds: Set<Clip.Kind>?

    public var id: String { bundleId }

    public init(bundleId: String, displayName: String, excludedKinds: Set<Clip.Kind>? = nil) {
        self.bundleId = bundleId
        self.displayName = displayName
        self.excludedKinds = excludedKinds.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// True when every clip kind from this app is excluded (`excludedKinds` is nil, empty, or lists
    /// every `Clip.Kind`).
    public var excludesAllKinds: Bool {
        guard let excludedKinds, !excludedKinds.isEmpty else { return true }
        return excludedKinds.count == Clip.Kind.allCases.count
    }

    /// True when clips of `kind` from this app must not be recorded.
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
        excludedKinds = Self.decodeKinds(rawKinds)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bundleId, forKey: .bundleId)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(Self.encodeKinds(excludedKinds), forKey: .excludedKinds)
    }

    public static func encodeKinds(_ kinds: Set<Clip.Kind>?) -> String? {
        guard let kinds, !kinds.isEmpty else { return nil }
        let sorted = kinds.map(\.rawValue).sorted()
        guard let data = try? JSONEncoder().encode(sorted),
            let json = String(data: data, encoding: .utf8)
        else { return nil }
        return json
    }

    public static func decodeKinds(_ raw: String?) -> Set<Clip.Kind>? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
            let names = try? JSONDecoder().decode([String].self, from: data)
        else { return nil }
        let kinds = Set(names.compactMap(Clip.Kind.init(rawValue:)))
        return kinds.isEmpty ? nil : kinds
    }
}
