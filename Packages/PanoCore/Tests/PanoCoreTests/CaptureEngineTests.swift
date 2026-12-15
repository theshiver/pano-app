import AppKit
import Darwin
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

    @Test func validSmallImageFileURLIsCaptured() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-img-ok-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let sampleBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let imageURL = folder.appendingPathComponent("sample.png")
        try sampleBytes.write(to: imageURL)

        let pb = NSPasteboard.general
        let saved = savePasteboard(pb)
        defer { restorePasteboard(pb, from: saved) }

        let engine = CaptureEngine(store: store)
        pb.clearContents()
        pb.writeObjects([imageURL as NSURL])

        let clipId = try #require(await engine.tick())
        let payload = try await store.payload(of: clipId)
        #expect(payload.contains { $0.uti == "public.file-url" })
        #expect(payload.first { $0.uti == "public.png" }?.data == sampleBytes)
    }

    @Test func symlinkImageFileURLSkipsImageBytes() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-img-symlink-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let targetURL = folder.appendingPathComponent("target.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: targetURL)
        let symlinkURL = folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)

        let pb = NSPasteboard.general
        let saved = savePasteboard(pb)
        defer { restorePasteboard(pb, from: saved) }

        let engine = CaptureEngine(store: store)
        pb.clearContents()
        pb.writeObjects([symlinkURL as NSURL])

        let clipId = try #require(await engine.tick())
        let payload = try await store.payload(of: clipId)
        #expect(payload.contains { $0.uti == "public.file-url" })
        #expect(!payload.contains { $0.uti == "public.png" })
    }

    @Test func fifoImageFileURLIsRejectedWithoutBlocking() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-img-fifo-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let fifoURL = folder.appendingPathComponent("pipe.png")
        try #require(mkfifo(fifoURL.path, 0o600) == 0)

        let pb = NSPasteboard.general
        let saved = savePasteboard(pb)
        defer { restorePasteboard(pb, from: saved) }

        let engine = CaptureEngine(store: store)
        pb.clearContents()
        pb.writeObjects([fifoURL as NSURL])

        let clipId = try #require(await engine.tick())
        let payload = try await store.payload(of: clipId)
        #expect(payload.contains { $0.uti == "public.file-url" })
        #expect(!payload.contains { $0.uti == "public.png" })
    }

    @Test func oversizedImageFileURLSkipsImageBytes() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-img-large-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let oversizedURL = folder.appendingPathComponent("huge.png")
        try #require(FileManager.default.createFile(atPath: oversizedURL.path, contents: nil))
        let handle = try FileHandle(forWritingTo: oversizedURL)
        try handle.truncate(atOffset: UInt64(CaptureEngine.maxCaptureBytes + 1))
        try handle.close()

        let pb = NSPasteboard.general
        let saved = savePasteboard(pb)
        defer { restorePasteboard(pb, from: saved) }

        let engine = CaptureEngine(store: store)
        pb.clearContents()
        pb.writeObjects([oversizedURL as NSURL])

        let clipId = try #require(await engine.tick())
        let payload = try await store.payload(of: clipId)
        #expect(payload.contains { $0.uti == "public.file-url" })
        #expect(!payload.contains { $0.uti == "public.png" })
    }

    @Test func oversizedPasteboardRepresentationIsSkipped() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pano-pb-large-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pb = NSPasteboard.general
        let saved = savePasteboard(pb)
        defer { restorePasteboard(pb, from: saved) }

        let item = NSPasteboardItem()
        item.setData(Data(count: CaptureEngine.maxCaptureBytes + 1), forType: .png)
        item.setString("kept text", forType: .string)

        let engine = CaptureEngine(store: store)
        pb.clearContents()
        pb.writeObjects([item])

        let clipId = try #require(await engine.tick())
        let payload = try await store.payload(of: clipId)
        #expect(!payload.contains { $0.uti == "public.png" })
        #expect(payload.contains { $0.uti == "public.utf8-plain-text" })
    }

    private func savePasteboard(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]]? {
        pb.pasteboardItems?.compactMap { item -> [(NSPasteboard.PasteboardType, Data)]? in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
    }

    private func restorePasteboard(_ pb: NSPasteboard, from saved: [[(NSPasteboard.PasteboardType, Data)]]?) {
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
