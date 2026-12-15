import Foundation
import Testing

@testable import PanoStore

@Test func parsesFiltersAndTerms() {
    let q = SearchQuery(parsing: "app:Safari type:url pinned: >7d hello world")
    #expect(q.app == "Safari")
    #expect(q.kind == .url)
    #expect(q.pinnedOnly)
    #expect(q.olderThan == 7 * 86_400.0)
    #expect(q.terms == "hello world")
    #expect(q.hasFilters)
}

@Test func parsesNewerThanAndUnits() {
    #expect(SearchQuery(parsing: "<2h").newerThan == 2 * 3_600.0)
    #expect(SearchQuery(parsing: ">30m").olderThan == 30 * 60.0)
    #expect(SearchQuery(parsing: "type:color").kind == .colour)
    #expect(!SearchQuery(parsing: "just text").hasFilters)
}

private func store() throws -> (Store, URL) {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pano-sq-\(UUID().uuidString)")
    return (try Store(folder: folder), folder)
}

private func clip(_ text: String, kind: Clip.Kind = .text, app: String? = nil) -> ClipCapture {
    ClipCapture(
        kind: kind, content: text,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(text.utf8))],
        sourceBundleId: app, sourceName: app
    )
}

@Test func filtersByType() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    try await s.insert(clip("https://a.com", kind: .url))
    try await s.insert(clip("plain note", kind: .text))
    let urls = try await s.search("type:url")
    #expect(urls.count == 1)
    #expect(urls[0].kind == .url)
}

@Test func filtersByAppAndTermTogether() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    try await s.insert(clip("invoice number 42", app: "Safari"))
    try await s.insert(clip("invoice draft", app: "Mail"))
    let hits = try await s.search("app:Safari invoice")
    #expect(hits.count == 1)
    #expect(hits[0].sourceName == "Safari")
}

@Test func filtersByAge() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()
    try await s.insert(clip("old"), now: now.addingTimeInterval(-10 * 86_400))
    try await s.insert(clip("recent"), now: now)
    #expect(try await s.search(">7d", now: now).map(\.content) == ["old"])
    #expect(try await s.search("<1h", now: now).map(\.content) == ["recent"])
}

@Test func pinnedFilter() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let id = try await s.insert(clip("keep me"))
    try await s.insert(clip("temporary"))
    try await s.setPinned(true, id: id)
    let pinned = try await s.search("pinned:")
    #expect(pinned.count == 1)
    #expect(pinned[0].content == "keep me")
}

@Test func parsesCaseInsensitiveFiltersAndQuotedAppNames() {
    let doubleQuoted = SearchQuery(parsing: "APP:\"Visual Studio Code\" TYPE:CODE PINNED: <1H >7D MixedCase")
    #expect(doubleQuoted.app == "Visual Studio Code")
    #expect(doubleQuoted.kind == .code)
    #expect(doubleQuoted.pinnedOnly)
    #expect(doubleQuoted.newerThan == 3_600.0)
    #expect(doubleQuoted.olderThan == 7 * 86_400.0)
    #expect(doubleQuoted.terms == "MixedCase")
    #expect(doubleQuoted.hasFilters)

    let singleQuoted = SearchQuery(parsing: "app:'Visual Studio Code' PINNED:TRUE >30M don't")
    #expect(singleQuoted.app == "Visual Studio Code")
    #expect(singleQuoted.pinnedOnly)
    #expect(singleQuoted.olderThan == 30 * 60.0)
    #expect(singleQuoted.terms == "don't")

    let contractionBeforeFilter = SearchQuery(parsing: "don't app:Safari")
    #expect(contractionBeforeFilter.app == "Safari")
    #expect(contractionBeforeFilter.terms == "don't")
}

@Test func filtersByQuotedMultiWordAppName() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    try await s.insert(clip("let x = 1", kind: .code, app: "Visual Studio Code"))
    try await s.insert(clip("let y = 2", kind: .code, app: "Xcode"))

    let hits = try await s.search("APP:\"Visual Studio Code\" TYPE:CODE")
    #expect(hits.count == 1)
    #expect(hits[0].sourceName == "Visual Studio Code")
}

@Test func filtersByAgeUsingLastSeenAtAfterRecopy() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()
    let tenDaysAgo = now.addingTimeInterval(-10 * 86_400)

    try await s.insert(clip("stale only"), now: tenDaysAgo)
    try await s.insert(clip("recopied clip"), now: tenDaysAgo)
    // Re-copying bumps last_seen_at to `now` while created_at stays 10 days ago.
    try await s.insert(clip("recopied clip"), now: now)

    #expect(try await s.search("<1H", now: now).map(\.content) == ["recopied clip"])
    #expect(try await s.search(">7D", now: now).map(\.content) == ["stale only"])
}

private func clipWithBundle(
    _ text: String,
    kind: Clip.Kind = .text,
    bundleId: String?,
    sourceName: String? = nil
) -> ClipCapture {
    ClipCapture(
        kind: kind,
        content: text,
        representations: [.init(uti: "public.utf8-plain-text", data: Data(text.utf8))],
        sourceBundleId: bundleId,
        sourceName: sourceName
    )
}

@Test func sourceBundleIdSetsHasFilters() {
    var query = SearchQuery(parsing: "")
    #expect(!query.hasFilters)
    query.sourceBundleId = "com.apple.Safari"
    #expect(query.hasFilters)
}

@Test func filtersByExactSourceBundleIdAndPreservesTypedAppSubstring() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()

    try await s.insert(
        clipWithBundle("safari clip", bundleId: "com.apple.Safari", sourceName: "Safari"),
        now: now
    )
    try await s.insert(
        clipWithBundle(
            "safari tech preview",
            bundleId: "com.apple.SafariTechnologyPreview",
            sourceName: "Safari Technology Preview"
        ),
        now: now.addingTimeInterval(10)
    )
    try await s.insert(
        clipWithBundle("notes named safari", bundleId: "com.example.Notes", sourceName: "Safari"),
        now: now.addingTimeInterval(20)
    )

    let exact = try await s.search("", sourceBundleId: "com.apple.Safari")
    #expect(exact.map(\.content) == ["safari clip"])

    let typedSubstring = try await s.search("app:Safari")
    #expect(typedSubstring.map(\.content) == ["notes named safari", "safari tech preview", "safari clip"])

    let combinedMatch = try await s.search("app:Safari", sourceBundleId: "com.apple.Safari")
    #expect(combinedMatch.map(\.content) == ["safari clip"])

    let combinedMismatch = try await s.search("app:Notes", sourceBundleId: "com.apple.Safari")
    #expect(combinedMismatch.isEmpty)
}

@Test func filtersBySourceBundleIdAndFTSTermsInPinnedOrder() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()

    let pinnedId = try await s.insert(
        clipWithBundle("config pinned", bundleId: "com.apple.dt.Xcode", sourceName: "Xcode"),
        now: now
    )
    try await s.setPinned(true, id: pinnedId)
    try await s.insert(
        clipWithBundle("config newest", bundleId: "com.apple.dt.Xcode", sourceName: "Xcode"),
        now: now.addingTimeInterval(10)
    )
    try await s.insert(
        clipWithBundle("unrelated xcode", bundleId: "com.apple.dt.Xcode", sourceName: "Xcode"),
        now: now.addingTimeInterval(20)
    )
    try await s.insert(
        clipWithBundle("config beta", bundleId: "com.apple.dt.XcodeBeta", sourceName: "Xcode Beta"),
        now: now.addingTimeInterval(30)
    )

    let hits = try await s.search("con", sourceBundleId: "com.apple.dt.Xcode")
    #expect(hits.map(\.content) == ["config pinned", "config newest"])
}

@Test func filtersByTypeCodeInPinnedOrder() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()

    let pinnedId = try await s.insert(clip("let pinned = 1", kind: .code), now: now)
    try await s.setPinned(true, id: pinnedId)
    try await s.insert(clip("let older = 2", kind: .code), now: now.addingTimeInterval(10))
    try await s.insert(clip("let newest = 3", kind: .code), now: now.addingTimeInterval(20))
    try await s.insert(clip("plain text", kind: .text), now: now.addingTimeInterval(30))

    let hits = try await s.search("type:code")
    #expect(hits.map(\.content) == ["let pinned = 1", "let newest = 3", "let older = 2"])
}

@Test func explainSearchUsesPinnedOrderIndexesWithoutTempBTree() async throws {
    let (s, folder) = try store()
    defer { try? FileManager.default.removeItem(at: folder) }

    let sourcePlan = try await s.explainSearch("", sourceBundleId: "com.apple.dt.Xcode").joined(separator: "\n")
    #expect(sourcePlan.contains("idx_clip_source_pinned_last_seen"))
    #expect(!sourcePlan.contains("USE TEMP B-TREE FOR ORDER BY"))

    let sourceFTSPlan = try await s.explainSearch("con", sourceBundleId: "com.apple.dt.Xcode").joined(separator: "\n")
    #expect(sourceFTSPlan.contains("idx_clip_source_pinned_last_seen"))
    #expect(!sourceFTSPlan.contains("USE TEMP B-TREE FOR ORDER BY"))

    let kindPlan = try await s.explainSearch("type:code").joined(separator: "\n")
    #expect(kindPlan.contains("idx_clip_kind_pinned_last_seen"))
    #expect(!kindPlan.contains("USE TEMP B-TREE FOR ORDER BY"))
}
