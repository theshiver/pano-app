import AppKit
import Foundation
import PanoStore
import Testing

@testable import PanoCore

/// These drive real ticks against the shared general pasteboard, so they must not run in
/// parallel with each other — hence a serialized suite. Each saves and restores the pasteboard
/// so a local run does not clobber the user's clipboard.
@Suite(.serialized)
struct CaptureEngineTests {
    @Test func tickRecordsANewCopy() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-capture-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.compactMap { item -> [(NSPasteboard.PasteboardType, Data)]? in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        defer {
            pb.clearContents()
            if let saved {
                pb.writeObjects(
                    saved.map { entries in
                        let it = NSPasteboardItem()
                        for (t, d) in entries { it.setData(d, forType: t) }
                        return it
                    }
                )
            }
        }

        let engine = CaptureEngine(store: store)
        pb.clearContents()
        pb.setString("captured by the engine", forType: .string)

        let id = await engine.tick()
        #expect(id != nil)
        let rows = try await store.recent()
        #expect(rows.contains { $0.content == "captured by the engine" })
    }

    @Test func excludedAppIsSkipped() async throws {
        // CaptureBuilder is the pure path; here we check the engine's exclusion gate via its own bundle id.
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-excl-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let frontmost = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        guard let frontmost else { return }  // headless CI may have no frontmost app; skip
        let engine = CaptureEngine(store: store, excludedBundleIds: [frontmost])

        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer { if let saved { pb.clearContents(); pb.setString(saved, forType: .string) } }
        pb.clearContents()
        pb.setString("from an excluded app", forType: .string)

        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)
    }

    @Test func partialExclusionRuleSkipsOnlyMatchingKind() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-excl-kind-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let frontmost = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        guard let frontmost else { return }  // headless CI may have no frontmost app; skip

        let rule = ExcludedApp(bundleId: frontmost, displayName: "Frontmost", excludedKinds: [.url])
        let engine = CaptureEngine(store: store, exclusions: [rule])

        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer {
            if let saved {
                pb.clearContents()
                pb.setString(saved, forType: .string)
            }
        }

        // URL is excluded by the partial rule.
        pb.clearContents()
        pb.setString("https://pano-app.com", forType: .string)
        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)

        // Plain text is allowed by the same rule.
        pb.clearContents()
        pb.setString("allowed plain text", forType: .string)
        #expect(await engine.tick() != nil)
        #expect(try await store.count() == 1)

        // Updating the rule to exclude all kinds blocks subsequent text copies.
        await engine.setExclusions([ExcludedApp(bundleId: frontmost, displayName: "Frontmost")])
        pb.clearContents()
        pb.setString("blocked after whole-app rule", forType: .string)
        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 1)
    }

    @Test func pausedEngineRecordsNothing() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-pause-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let engine = CaptureEngine(store: store)
        await engine.setPaused(true)

        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer {
            if let saved {
                pb.clearContents()
                pb.setString(saved, forType: .string)
            }
        }
        pb.clearContents()
        pb.setString("while paused", forType: .string)

        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)
    }

    @Test func resumeAfterPauseDoesNotBackfill() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-resume-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        let engine = CaptureEngine(store: store)
        await engine.setPaused(true)

        pb.clearContents()
        pb.setString("copied while paused", forType: .string)
        #expect(await engine.tick() == nil)

        await engine.setPaused(false)
        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)

        pb.clearContents()
        pb.setString("copied after resume", forType: .string)
        #expect(await engine.tick() != nil)
        let rows = try await store.recent()
        #expect(rows.count == 1)
        #expect(rows.first?.content == "copied after resume")
    }

    @Test func excludedSourceTypeIsSkippedEvenWhenOtherAppIsFrontmost() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-src-excl-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let excludedId = "com.example.excluded-password-manager"
        let engine = CaptureEngine(store: store, excludedBundleIds: [excludedId])

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        let item = NSPasteboardItem()
        item.setData(Data("secret from source".utf8), forType: .string)
        item.setData(Data(excludedId.utf8), forType: NSPasteboard.PasteboardType(PasteboardUTIs.source))
        pb.clearContents()
        pb.writeObjects([item])

        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)
    }

    @Test func sourceTypeAttributesCopyToExplicitBundleId() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-src-attr-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let explicitId = "com.example.explicit-source"
        let engine = CaptureEngine(store: store)

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        let item = NSPasteboardItem()
        item.setData(Data("explicit source copy".utf8), forType: .string)
        item.setData(Data(explicitId.utf8), forType: NSPasteboard.PasteboardType(PasteboardUTIs.source))
        pb.clearContents()
        pb.writeObjects([item])

        #expect(await engine.tick() != nil)
        let rows = try await store.recent()
        #expect(rows.first?.content == "explicit source copy")
        #expect(rows.first?.sourceBundleId == explicitId)
    }

    @Test func blankSourceTypeFallsBackToDeactivatingApp() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-src-blank-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let engine = CaptureEngine(store: store)

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        let item = NSPasteboardItem()
        item.setData(Data("blank source copy".utf8), forType: .string)
        item.setData(Data("  \n\t ".utf8), forType: NSPasteboard.PasteboardType(PasteboardUTIs.source))
        pb.clearContents()
        pb.writeObjects([item])

        let id = await engine.handleApplicationDeactivation(
            bundleId: "com.example.deactivating", name: "Deactivating App"
        )
        #expect(id != nil)
        let rows = try await store.recent()
        #expect(rows.first?.sourceBundleId == "com.example.deactivating")
        #expect(rows.first?.sourceName == "Deactivating App")
    }

    @Test func appDeactivationAttributesPendingChangeAndAvoidsDuplicate() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-deact-attr-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let engine = CaptureEngine(store: store)

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        pb.clearContents()
        pb.setString("copied right before switch", forType: .string)

        let id = await engine.handleApplicationDeactivation(
            bundleId: "com.example.previous", name: "Previous App"
        )
        #expect(id != nil)
        #expect(await engine.tick() == nil)

        let rows = try await store.recent()
        #expect(rows.count == 1)
        #expect(rows.first?.content == "copied right before switch")
        #expect(rows.first?.sourceBundleId == "com.example.previous")
        #expect(rows.first?.sourceName == "Previous App")
    }

    @Test func appDeactivationFromExcludedAppSkipsPendingChange() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-deact-excl-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let excludedId = "com.example.secret-vault"
        let engine = CaptureEngine(store: store, excludedBundleIds: [excludedId])

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        pb.clearContents()
        pb.setString("secret copied right before switch", forType: .string)

        let id = await engine.handleApplicationDeactivation(bundleId: excludedId, name: "Secret Vault")
        #expect(id == nil)
        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)
    }

    private static func snapshot(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]]? {
        pb.pasteboardItems?.compactMap { item -> [(NSPasteboard.PasteboardType, Data)]? in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private static func restore(_ saved: [[(NSPasteboard.PasteboardType, Data)]]?, to pb: NSPasteboard) {
        pb.clearContents()
        guard let saved else { return }
        pb.writeObjects(
            saved.map { entries in
                let item = NSPasteboardItem()
                for (type, data) in entries { item.setData(data, forType: type) }
                return item
            }
        )
    }
}
