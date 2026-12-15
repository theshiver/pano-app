import AppKit
import Foundation
import PanoStore
import Testing
import os

@testable import PanoCore

@Suite(.serialized)
struct PasteboardAccessMonitorTests {
    @Test func mapsAllFourAccessBehaviorCases() {
        #expect(PasteboardAccessMonitor.mapBehavior(.default) == .default)
        #expect(PasteboardAccessMonitor.mapBehavior(.ask) == .ask)
        #expect(PasteboardAccessMonitor.mapBehavior(.alwaysAllow) == .alwaysAllow)
        #expect(PasteboardAccessMonitor.mapBehavior(.alwaysDeny) == .alwaysDeny)
    }

    @Test func timeoutFallsBackToAlwaysAllow() async {
        let monitor = PasteboardAccessMonitor(
            timeout: .milliseconds(60),
            accessBehaviorProvider: {
                Thread.sleep(forTimeInterval: 1.0)
                return .alwaysDeny
            }
        )

        let clock = ContinuousClock()
        let start = clock.now
        let state = await monitor.queryAccessState()
        let elapsed = start.duration(to: clock.now)

        #expect(state == .alwaysAllow)
        #expect(elapsed < .milliseconds(500))
    }

    @Test func returnsProviderStateBeforeTimeout() async {
        let monitor = PasteboardAccessMonitor(
            timeout: .milliseconds(500),
            accessBehaviorProvider: { .ask },
            kindDetector: { .url }
        )

        #expect(await monitor.queryAccessState() == .ask)
        #expect(await monitor.detectKind() == .url)
    }

    @Test func classifiesDetectedClipboardKinds() {
        #expect(PasteboardAccessMonitor.classify(types: [PasteboardUTIs.png], detectedPatterns: []) == .image)
        #expect(
            PasteboardAccessMonitor.classify(
                types: [NSPasteboard.PasteboardType.fileURL.rawValue],
                detectedPatterns: []
            ) == .file
        )
        #expect(PasteboardAccessMonitor.classify(types: [], detectedPatterns: [.probableWebURL]) == .url)
        #expect(PasteboardAccessMonitor.classify(types: [], detectedPatterns: [.probableWebSearch]) == .text)
        #expect(PasteboardAccessMonitor.classify(types: [], detectedPatterns: [.number]) == .text)
        #expect(
            PasteboardAccessMonitor.classify(
                types: [NSPasteboard.PasteboardType.string.rawValue],
                detectedPatterns: []
            ) == .text
        )
        #expect(PasteboardAccessMonitor.classify(types: [], detectedPatterns: []) == .unknown)
    }

    @Test func captureEngineSkipsReadsWhenAlwaysDeny() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-denied-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let saved { pb.setString(saved, forType: .string) }
        }

        let monitor = PasteboardAccessMonitor(
            timeout: .milliseconds(200),
            accessBehaviorProvider: { .alwaysDeny },
            kindDetector: { .image }
        )
        let engine = CaptureEngine(store: store, accessMonitor: monitor, onboardingCompleted: true)

        let published = OSAllocatedUnfairLock<(PasteboardAccessState, DetectedClipboardKind?)?>(initialState: nil)
        await engine.setOnAccessChange { state, kind in
            published.withLock { $0 = (state, kind) }
        }

        pb.clearContents()
        pb.setString("should not be read when denied", forType: .string)

        let inserted = await engine.tick()
        #expect(inserted == nil)
        #expect(try await store.count() == 0)

        let snapshot = published.withLock { $0 }
        #expect(snapshot?.0 == .alwaysDeny)
        #expect(snapshot?.1 == .image)
    }

    @Test func captureEngineSkipsDefaultBeforeOnboardingAndCapturesAfter() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-default-onboarding-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let saved { pb.setString(saved, forType: .string) }
        }

        let monitor = PasteboardAccessMonitor(
            timeout: .milliseconds(200),
            accessBehaviorProvider: { .default },
            kindDetector: { .text }
        )
        let engine = CaptureEngine(store: store, accessMonitor: monitor, onboardingCompleted: false)

        pb.clearContents()
        pb.setString("copied before onboarding finishes", forType: .string)

        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)

        await engine.setOnboardingCompleted(true)
        let inserted = await engine.tick()
        #expect(inserted != nil)
        #expect(try await store.count() == 1)
    }
}
