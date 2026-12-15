import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PanoStore
@testable import PanoUI

private func makeClipItem(id: Int64, kind: Clip.Kind = .text, content: String?) -> ClipListItem {
    ClipListItem(
        id: id,
        kind: kind,
        content: content,
        sourceBundleId: nil,
        sourceName: nil,
        isPinned: false,
        isMasked: false,
        sensitivity: .none,
        copyCount: 1,
        lastSeenAt: Date(),
        ocrText: nil
    )
}

private func makeImage() -> NSImage {
    NSImage(size: NSSize(width: 1, height: 1))
}

private func makeHighlight(_ text: String) -> CodeText.Result {
    CodeText.Result(text: AttributedString(text), background: .clear, foreground: .primary)
}

@MainActor
@Test func capacityEvictionUsesWriteOrderWithoutRefreshingOnRead() {
    let cache = PreviewCache()
    var inserted: [Int64: NSImage] = [:]

    for id in Int64(1)...Int64(30) {
        let image = makeImage()
        inserted[id] = image
        cache.setImage(image, for: id)
    }

    // Reading the oldest entry must not promote it in write-order eviction.
    #expect(cache.image(for: 1) === inserted[1])

    let extra = makeImage()
    cache.setImage(extra, for: 31)

    #expect(cache.image(for: 1) == nil)
    #expect(cache.image(for: 2) === inserted[2])
    #expect(cache.image(for: 31) === extra)
}

@MainActor
@Test func overwriteMovesKeyToBackOfEvictionOrder() {
    let cache = PreviewCache()

    for id in Int64(1)...Int64(30) {
        cache.setImage(makeImage(), for: id)
    }

    let updatedFirst = makeImage()
    cache.setImage(updatedFirst, for: 1)
    cache.setImage(makeImage(), for: 31)

    #expect(cache.image(for: 1) === updatedFirst)
    #expect(cache.image(for: 2) == nil)
    #expect(cache.image(for: 31) != nil)
}

@MainActor
@Test func negativeHitsAreCachedForLanguageAndSwatchColor() {
    let cache = PreviewCache()

    let plainCodeItem = makeClipItem(id: 1, kind: .code, content: "plain prose without syntax")
    let swiftCodeSameId = makeClipItem(
        id: 1,
        kind: .code,
        content: "func greet() -> String {\n    let message = \"hello\"\n    return message\n}"
    )

    #expect(cache.language(for: plainCodeItem) == nil)
    // Negative cache hit prevents re-detection for the same clip id.
    #expect(cache.language(for: swiftCodeSameId) == nil)

    cache.invalidate(id: 1)
    #expect(cache.language(for: swiftCodeSameId) == .swift)

    let nonColorItem = makeClipItem(id: 2, kind: .colour, content: "not a colour")
    let hexColorSameId = makeClipItem(id: 2, kind: .colour, content: "#ff3366")

    #expect(cache.swatchColor(for: nonColorItem) == nil)
    // Negative cache hit prevents re-parsing for the same clip id.
    #expect(cache.swatchColor(for: hexColorSameId) == nil)

    cache.invalidate(id: 2)
    #expect(cache.swatchColor(for: hexColorSameId) != nil)
}

@MainActor
@Test func invalidatePrunesEntriesAndEvictionOrder() {
    let cache = PreviewCache()

    for id in Int64(1)...Int64(30) {
        cache.setImage(makeImage(), for: id)
    }

    cache.invalidate(id: 30)
    #expect(cache.image(for: 30) == nil)

    // Inserting one more item brings count back to 30 and must not evict id 1.
    cache.setImage(makeImage(), for: 31)
    #expect(cache.image(for: 1) != nil)
    #expect(cache.image(for: 31) != nil)

    // One further insertion exceeds the 30-item limit and evicts id 1.
    cache.setImage(makeImage(), for: 32)
    #expect(cache.image(for: 1) == nil)
    #expect(cache.image(for: 2) != nil)
}

@MainActor
@Test func invalidatePrunesAllThemesForCompositeHighlightKey() {
    let cache = PreviewCache()

    for id in Int64(1)...Int64(38) {
        cache.setHighlight(makeHighlight("clip-\(id)"), for: id, theme: "dark")
    }
    cache.setHighlight(makeHighlight("target-dark"), for: 99, theme: "dark")
    cache.setHighlight(makeHighlight("target-light"), for: 99, theme: "light")

    cache.invalidate(id: 99)
    #expect(cache.highlight(for: 99, theme: "dark") == nil)
    #expect(cache.highlight(for: 99, theme: "light") == nil)

    // Two slots were freed in both storage and eviction order.
    cache.setHighlight(makeHighlight("clip-100"), for: 100, theme: "dark")
    cache.setHighlight(makeHighlight("clip-101"), for: 101, theme: "dark")
    #expect(cache.highlight(for: 1, theme: "dark") != nil)
    #expect(cache.highlight(for: 2, theme: "dark") != nil)

    // The 41st entry evicts id 1 while preserving id 2.
    cache.setHighlight(makeHighlight("clip-102"), for: 102, theme: "dark")
    #expect(cache.highlight(for: 1, theme: "dark") == nil)
    #expect(cache.highlight(for: 2, theme: "dark") != nil)
}

@MainActor
@Test func clearAllRemovesAllBoundedCachesAndResetsOrder() {
    let cache = PreviewCache()

    cache.setRich(AttributedString("rich"), for: 1)
    cache.setHighlight(makeHighlight("code"), for: 1, theme: "dark")
    cache.setMarkdown(AttributedString("md"), for: 1)
    cache.setImage(makeImage(), for: 1)
    cache.setThumbnail(makeImage(), for: 1)
    _ = cache.language(for: makeClipItem(id: 1, kind: .code, content: "plain text"))
    _ = cache.swatchColor(for: makeClipItem(id: 1, kind: .colour, content: "not a colour"))

    cache.clearAll()

    #expect(cache.rich(for: 1) == nil)
    #expect(cache.highlight(for: 1, theme: "dark") == nil)
    #expect(cache.markdown(for: 1) == nil)
    #expect(cache.image(for: 1) == nil)
    #expect(cache.thumbnail(for: 1) == nil)
    #expect(
        cache.language(
            for: makeClipItem(
                id: 1,
                kind: .code,
                content: "func run() -> Int {\n    let x = 1\n    return x\n}"
            )
        ) == .swift
    )
    #expect(cache.swatchColor(for: makeClipItem(id: 1, kind: .colour, content: "#00ff88")) != nil)

    // Filling images up to its limit after clearAll must retain every entry.
    for id in Int64(1)...Int64(30) {
        cache.setImage(makeImage(), for: id)
    }
    #expect(cache.image(for: 1) != nil)
    #expect(cache.image(for: 30) != nil)
}
