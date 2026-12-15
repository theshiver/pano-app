import Foundation

/// Errors thrown by pinboard store mutations.
public enum PinboardError: Error, Equatable, Sendable {
    case emptyName
}
