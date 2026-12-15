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

    @Test func pasteServiceTextWriteIsNotRecaptured() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-self-text-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        let engine = CaptureEngine(store: store)
        await MainActor.run {
            PasteService.write([("public.utf8-plain-text", Data("pasted by pano".utf8))])
        }

        let types = Set(pb.pasteboardItems?.flatMap { $0.types.map(\.rawValue) } ?? [])
        #expect(types.contains(PasteboardUTIs.selfOrigin))
        #expect(pb.string(forType: .string) == "pasted by pano")

        #expect(await engine.tick() == nil)
        #expect(try await store.count() == 0)
    }

    @Test func pasteServiceFileURLWriteIsNotRecaptured() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-self-file-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        defer { Self.restore(saved, to: pb) }

        let firstURL = "file:///tmp/pano-first.txt"
        let secondURL = "file:///tmp/pano-second.txt"
        let engine = CaptureEngine(store: store)
        await MainActor.run {
            PasteService.write([
                ("public.file-url", Data(firstURL.utf8)),
                ("public.file-url", Data(secondURL.utf8)),
            ])
        }

        let items = pb.pasteboardItems ?? []
        #expect(items.count == 2)
        let types = Set(items.flatMap { $0.types.map(\.rawValue) })
        #expect(types.contains(PasteboardUTIs.selfOrigin))
        #expect(types.contains("public.file-url"))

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

    private static func snapshot(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]]? {
        pb.pasteboardItems?.compactMap { item -> [(NSPasteboard.PasteboardType, Data)]? in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
    }

    private static func restore(_ saved: [[(NSPasteboard.PasteboardType, Data)]]?, to pb: NSPasteboard) {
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
}
