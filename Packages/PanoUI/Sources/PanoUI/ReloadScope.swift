import Foundation

public struct ReloadScope: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let items = ReloadScope(rawValue: 1 << 0)
    public static let pinboards = ReloadScope(rawValue: 1 << 1)
    public static let chrome = ReloadScope(rawValue: 1 << 2)
    public static let all: ReloadScope = [.items, .pinboards, .chrome]
}
