import AppKit
import Foundation
import Observation
import SwiftUI
import Testing
import os

@testable import PanoStore
@testable import PanoUI

private func makeItem(
    id: Int64 = 1,
    kind: Clip.Kind = .text,
    content: String? = "hello world",
    sourceBundleId: String? = "com.apple.dt.Xcode",
    sourceName: String? = "Xcode",
    isPinned: Bool = false,
    isMasked: Bool = false,
    sensitivity: Clip.Sensitivity = .none,
    copyCount: Int = 1,
    lastSeenAt: Date = Date(),
    ocrText: String? = nil
) -> ClipListItem {
    ClipListItem(
        id: id,
        kind: kind,
        content: content,
        sourceBundleId: sourceBundleId,
        sourceName: sourceName,
        isPinned: isPinned,
        isMasked: isMasked,
        sensitivity: sensitivity,
        copyCount: copyCount,
        lastSeenAt: lastSeenAt,
        ocrText: ocrText
    )
}

@MainActor
private func makeModel() throws -> (PanelModel, Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pano-cliprow-\(UUID().uuidString)", isDirectory: true)
    let store = try Store(folder: folder)
    let actions = PanelActions(paste: { _, _ in }, pasteText: { _, _ in }, close: {})
    return (PanelModel(store: store, actions: actions), store, folder)
}

@MainActor
@Test func clipRowEqualityIgnoresThumbnailClosureAndTracksVisibleState() {
    let now = Date()
    let item = makeItem(id: 1, content: "alpha", lastSeenAt: now)

    let rowA = ClipRow(
        item: item, isSelected: false, quickRank: 1, showLanguage: true, loadThumbnail: { _ in nil }
    )
    let rowB = ClipRow(
        item: item, isSelected: false, quickRank: 1, showLanguage: true, loadThumbnail: { _ in NSImage() }
    )
    #expect(rowA == rowB)

    let selectedRow = ClipRow(item: item, isSelected: true, quickRank: 1, showLanguage: true)
    #expect(rowA != selectedRow)

    let differentRankRow = ClipRow(item: item, isSelected: false, quickRank: 2, showLanguage: true)
    #expect(rowA != differentRankRow)

    let nilRankRow = ClipRow(item: item, isSelected: false, quickRank: nil, showLanguage: true)
    #expect(rowA != nilRankRow)

    let noLanguageRow = ClipRow(item: item, isSelected: false, quickRank: 1, showLanguage: false)
    #expect(rowA != noLanguageRow)

    var pinnedItem = item
    pinnedItem.isPinned = true
    let pinnedRow = ClipRow(item: pinnedItem, isSelected: false, quickRank: 1, showLanguage: true)
    #expect(rowA != pinnedRow)
}

@MainActor
@Test func accessibilityTextFormatsNormalMaskedAndPlaceholderClips() {
    let now = Date()

    let normal = ClipRow(
        item: makeItem(kind: .text, content: "first line\nsecond line", sourceName: "Notes", lastSeenAt: now),
        isSelected: false
    )
    #expect(normal.accessibilityText == "text, first line, Notes · now")

    let masked = ClipRow(
        item: makeItem(
            kind: .text, content: "super-secret-token", sourceName: "1Password", isMasked: true, lastSeenAt: now
        ),
        isSelected: false
    )
    #expect(masked.accessibilityText == "text, hidden, not stored · 1Password · now")

    let imageNil = ClipRow(
        item: makeItem(kind: .image, content: nil, sourceName: "Preview", lastSeenAt: now),
        isSelected: false
    )
    #expect(imageNil.accessibilityText == "image, Image, Preview · now")

    let imageEmpty = ClipRow(
        item: makeItem(kind: .image, content: "", sourceName: "Preview", lastSeenAt: now),
        isSelected: false
    )
    #expect(imageEmpty.accessibilityText == "image, Image, Preview · now")

    let fileNil = ClipRow(
        item: makeItem(kind: .file, content: nil, sourceName: "Finder", lastSeenAt: now),
        isSelected: false
    )
    #expect(fileNil.accessibilityText == "file, File, Finder · now")

    let fileEmpty = ClipRow(
        item: makeItem(kind: .file, content: "", sourceName: "Finder", lastSeenAt: now),
        isSelected: false
    )
    #expect(fileEmpty.accessibilityText == "file, File, Finder · now")
}

@MainActor
@Test func accessibilityTextBoundsLargeClips() {
    let oneMegabyte = String(repeating: "a", count: 1_000_000)
    let item = makeItem(kind: .text, content: oneMegabyte, sourceName: "Terminal", lastSeenAt: Date())
    let row = ClipRow(item: item, isSelected: false)

    let clock = ContinuousClock()
    var label = ""
    let elapsed = clock.measure {
        for _ in 0..<50 {
            label = row.accessibilityText
        }
    }

    #expect(row.firstLine.count == 200)
    #expect(label == "text, \(String(repeating: "a", count: 200)), Terminal · now")
    #expect(label.count < 300)
    #expect(elapsed < .seconds(1))
}

@Test func quickRanksMapFirstNineItemsOnlyWhenCommandHeld() {
    let items = (1...12).map { index in
        makeItem(id: Int64(index * 10), content: "clip \(index)")
    }

    #expect(ClipListView.quickRanks(for: items, commandHeld: false).isEmpty)

    let ranks = ClipListView.quickRanks(for: items, commandHeld: true)
    #expect(ranks.count == 9)
    for offset in 0..<9 {
        #expect(ranks[items[offset].id] == offset + 1)
    }
    for offset in 9..<12 {
        #expect(ranks[items[offset].id] == nil)
    }

    let shortItems = Array(items.prefix(3))
    let shortRanks = ClipListView.quickRanks(for: shortItems, commandHeld: true)
    #expect(shortRanks == [10: 1, 20: 2, 30: 3])
    #expect(ClipListView.quickRanks(for: [], commandHeld: true).isEmpty)
}

@MainActor
@Test func panelViewBodyDoesNotTrackSelectionOrCommandHeld() async throws {
    let (model, store, folder) = try makeModel()
    defer { try? FileManager.default.removeItem(at: folder) }

    try await store.insert(
        ClipCapture(
            kind: .text, content: "one",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("one".utf8))]
        )
    )
    try await store.insert(
        ClipCapture(
            kind: .text, content: "two",
            representations: [.init(uti: "public.utf8-plain-text", data: Data("two".utf8))]
        )
    )
    model.activate()
    try await Task.sleep(for: .milliseconds(50))

    let view = PanelView(model: model)
    let invalidated = OSAllocatedUnfairLock(initialState: false)
    withObservationTracking {
        _ = view.body
    } onChange: {
        invalidated.withLock { $0 = true }
    }

    model.moveSelection(by: 1)
    model.commandHeld = true
    #expect(!invalidated.withLock { $0 })

    // Positive control: a property PanelView.body reads still triggers observation tracking.
    model.requestSearchFocus()
    #expect(invalidated.withLock { $0 })
}
