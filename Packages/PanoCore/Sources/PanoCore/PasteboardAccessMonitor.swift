import AppKit
import Foundation
import os

/// Mirror of `NSPasteboard.AccessBehavior` (macOS 15.4+) so capture and UI logic can reason about
/// pasteboard permission states in Swift 6 and unit tests without depending directly on live system state.
public enum PasteboardAccessState: String, Sendable, Equatable, CaseIterable {
    case `default`
    case ask
    case alwaysAllow
    case alwaysDeny

    public init(_ behavior: NSPasteboard.AccessBehavior) {
        switch behavior {
        case .default:
            self = .default
        case .ask:
            self = .ask
        case .alwaysAllow:
            self = .alwaysAllow
        case .alwaysDeny:
            self = .alwaysDeny
        @unknown default:
            self = .alwaysAllow
        }
    }
}

/// High-level kind detected on the pasteboard without reading raw clipboard contents.
public enum DetectedClipboardKind: String, Sendable, Equatable, CaseIterable {
    case text
    case url
    case image
    case file
    case unknown
}

/// Queries `NSPasteboard.general.accessBehavior` off the main thread with a timeout guard and
/// performs non-prompting content-kind detection via `NSPasteboard.detect(patterns:completionHandler:)`.
public struct PasteboardAccessMonitor: Sendable {
    public static let defaultTimeout: Duration = .milliseconds(1500)

    private let timeout: Duration
    private let accessBehaviorProvider: @Sendable () -> PasteboardAccessState
    private let kindDetector: @Sendable () async -> DetectedClipboardKind

    public init(
        timeout: Duration = defaultTimeout,
        accessBehaviorProvider: @escaping @Sendable () -> PasteboardAccessState = Self.systemAccessBehavior,
        kindDetector: @escaping @Sendable () async -> DetectedClipboardKind = Self.systemDetectKind
    ) {
        self.timeout = timeout
        self.accessBehaviorProvider = accessBehaviorProvider
        self.kindDetector = kindDetector
    }

    /// Queries the current pasteboard access state on a detached task guarded by `timeout`.
    /// Returns `.alwaysAllow` on timeout so capture never deadlocks if the pasteboard server stalls.
    public func queryAccessState() async -> PasteboardAccessState {
        let provider = accessBehaviorProvider
        let timeout = timeout
        return await withCheckedContinuation { continuation in
            let gate = OnceContinuation(continuation)

            let timeoutTask = Task {
                try? await Task.sleep(for: timeout)
                gate.resume(returning: .alwaysAllow)
            }

            Task.detached(priority: .utility) {
                let state = provider()
                timeoutTask.cancel()
                gate.resume(returning: state)
            }
        }
    }

    /// Detects the broad kind of content currently on the clipboard without reading raw data.
    public func detectKind() async -> DetectedClipboardKind {
        await kindDetector()
    }

    public static func mapBehavior(_ behavior: NSPasteboard.AccessBehavior) -> PasteboardAccessState {
        PasteboardAccessState(behavior)
    }

    public static func systemAccessBehavior() -> PasteboardAccessState {
        PasteboardAccessState(NSPasteboard.general.accessBehavior)
    }

    public static func systemDetectKind() async -> DetectedClipboardKind {
        let pb = NSPasteboard.general
        let typeStrings = Set((pb.types ?? []).map(\.rawValue))
        if !typeStrings.isDisjoint(with: PasteboardUTIs.imageUTIs) {
            return .image
        }
        if typeStrings.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            return .file
        }

        let patterns: Set<NSPasteboard.DetectionPattern> = [
            .probableWebURL,
            .probableWebSearch,
            .number,
        ]
        let detected = await detectPatterns(on: pb, patterns: patterns, timeout: defaultTimeout)
        return classify(types: typeStrings, detectedPatterns: detected)
    }

    public static func classify(
        types: Set<String>,
        detectedPatterns: Set<NSPasteboard.DetectionPattern>
    ) -> DetectedClipboardKind {
        if !types.isDisjoint(with: PasteboardUTIs.imageUTIs) {
            return .image
        }
        if types.contains(NSPasteboard.PasteboardType.fileURL.rawValue) {
            return .file
        }
        if detectedPatterns.contains(.probableWebURL) || types.contains(NSPasteboard.PasteboardType.URL.rawValue) {
            return .url
        }
        if detectedPatterns.contains(.probableWebSearch)
            || detectedPatterns.contains(.number)
            || types.contains(NSPasteboard.PasteboardType.string.rawValue)
            || types.contains(NSPasteboard.PasteboardType.rtf.rawValue)
            || types.contains(NSPasteboard.PasteboardType.html.rawValue)
        {
            return .text
        }
        return .unknown
    }

    private static func detectPatterns(
        on pasteboard: NSPasteboard,
        patterns: Set<NSPasteboard.DetectionPattern>,
        timeout: Duration
    ) async -> Set<NSPasteboard.DetectionPattern> {
        await withCheckedContinuation { continuation in
            let gate = OnceContinuation(continuation)

            let timeoutTask = Task {
                try? await Task.sleep(for: timeout)
                gate.resume(returning: [])
            }

            pasteboard.detect(patterns: patterns) { result in
                timeoutTask.cancel()
                switch result {
                case .success(let matched):
                    gate.resume(returning: matched)
                case .failure:
                    gate.resume(returning: [])
                }
            }
        }
    }
}

private struct OnceContinuation<Value: Sendable>: Sendable {
    private let storage: OSAllocatedUnfairLock<CheckedContinuation<Value, Never>?>

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.storage = OSAllocatedUnfairLock(initialState: continuation)
    }

    func resume(returning value: Value) {
        let continuation = storage.withLock { slot -> CheckedContinuation<Value, Never>? in
            defer { slot = nil }
            return slot
        }
        continuation?.resume(returning: value)
    }
}
