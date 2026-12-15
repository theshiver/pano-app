import Testing

@testable import PanoCore

@Test func rejectsMarkerTypes() {
    for marker in PasteboardUTIs.markers {
        #expect(PasteboardUTIs.filteredUTIs(from: [marker, "public.utf8-plain-text"]) == nil)
        #expect(PasteboardUTIs.filteredUTIs(from: ["public.png", marker]) == nil)
    }
}

@Test func filtersToWhitelistAndReturnsEmptyWhenNoneMatch() {
    let filtered = PasteboardUTIs.filteredUTIs(from: [
        "com.apple.finder.noderef",
        "public.utf8-plain-text",
        "dyn.abc123",
        "public.html",
    ])
    #expect(filtered == ["public.utf8-plain-text", "public.html"])

    // No markers and no whitelisted types returns an empty array, not nil,
    // so CaptureEngine can still run the Finder image-file fallback.
    #expect(PasteboardUTIs.filteredUTIs(from: ["dyn.abc123", "com.apple.finder.noderef"]) == [])
    #expect(PasteboardUTIs.filteredUTIs(from: []) == [])
}

@Test func prefersPNGOverTIFF() {
    #expect(PasteboardUTIs.filteredUTIs(from: ["public.tiff", "public.png"]) == ["public.png"])
    #expect(PasteboardUTIs.filteredUTIs(from: ["public.png", "public.tiff"]) == ["public.png"])
    #expect(PasteboardUTIs.filteredUTIs(from: ["public.tiff"]) == ["public.tiff"])
}

@Test func preservesOrderAndDeduplicatesFirstWins() {
    let types = [
        "public.rtf",
        "public.html",
        "public.utf8-plain-text",
        "public.rtf",
        "public.html",
        "public.file-url",
        "public.utf8-plain-text",
    ]
    #expect(
        PasteboardUTIs.filteredUTIs(from: types) == [
            "public.rtf",
            "public.html",
            "public.utf8-plain-text",
            "public.file-url",
        ]
    )
}
