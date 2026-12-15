import AppKit
import Foundation
import PanoCore
import PanoStore
import PanoTransforms

public enum OCRStatus: Sendable, Equatable {
    case scanning
    case empty
    case failed
}

@MainActor
@Observable
public final class PanelModel {
    public private(set) var items: [ClipListItem] = []
    public private(set) var apps: [SourceApp] = []
    public private(set) var selectedAppId: String? {
        didSet {
            if !suppressFilterReloads, selectedAppId != oldValue {
                reload(scope: .items)
            }
        }
    }
    public private(set) var pinboards: [Pinboard] = []
    public private(set) var totalCount = 0
    public private(set) var storageBytes: Int64 = 0
    public private(set) var selectedPinboardId: Int64? {
        didSet {
            if !suppressFilterReloads, selectedPinboardId != oldValue {
                reload(scope: .items)
            }
        }
    }
    public var query: String = "" {
        didSet {
            if !suppressFilterReloads, query != oldValue {
                reloadSearch()
            }
        }
    }
    public private(set) var selectedId: Int64? {
        didSet {
            if selectedId != oldValue {
                // The scan keeps running so its text still becomes searchable; only the indicator goes.
                if let oldValue, ocrStatusByClipId[oldValue] == .scanning {
                    ocrStatusByClipId.removeValue(forKey: oldValue)
                }
                clearRevealState()
                let (_, transformToken) = Self.splitTransformToken(query)
                let desiredTransformId = preferredTransformId(
                    for: selectedItem,
                    queryTransformToken: transformToken
                )
                setActiveTransformIdSilently(desiredTransformId)
                scheduleTransformsForSelectedItem(applyQueryTransform: true)
            }
        }
    }
    public private(set) var revealedClipId: Int64?
    public var revealTimeout: Duration = .seconds(15)
    public var activeTransformId: String? {
        didSet {
            if activeTransformId != oldValue {
                if activeTransformId != nil { prefs?.usedPowerFeature = true }
                if !suppressTransformRecompute {
                    scheduleTransformOutput()
                }
            }
        }
    }
    public private(set) var availableTransforms: [any Transform] = []
    public private(set) var transformOutput: TransformOutput?
    public private(set) var unavailableTransformId: String?

    public var unavailableTransformTitle: String? {
        guard let unavailableTransformId else { return nil }
        return Self.transformTitle(for: unavailableTransformId)
    }

    public var prefs: Preferences?
    public var update: UpdateModel?
    public var highlightCode: Bool {
        get { prefs?.highlightCode ?? true }
        set { prefs?.highlightCode = newValue }
    }
    public var syntaxTheme: String { prefs?.syntaxTheme ?? "atom-one-dark" }
    public var ocrEnabled: Bool {
        get { prefs?.ocrEnabled ?? true }
        set { prefs?.ocrEnabled = newValue }
    }
    public var onOCRChanged: ((Bool) -> Void)?
    private var renderMarkdown: Bool { prefs?.renderMarkdown ?? true }
    public var commandHeld: Bool = false
    public var supportsAutoPaste = false
    public var isAccessibilityTrusted: (@MainActor () -> Bool)?
    public var searchDebounce: Duration = .zero

    public var autoPasteActive: Bool {
        supportsAutoPaste && (prefs?.autoPaste == true) && (isAccessibilityTrusted?() ?? false)
    }

    public private(set) var focusRequests = 0
    public func requestSearchFocus() { focusRequests += 1 }
    public private(set) var ocrStatusByClipId: [Int64: OCRStatus] = [:]
    public func ocrStatus(for id: Int64) -> OCRStatus? { ocrStatusByClipId[id] }

    struct TransformEvaluator: Sendable {
        var applicable: @Sendable (String) -> [any Transform]
        var apply: @Sendable (any Transform, String) throws -> TransformOutput

        static let live = TransformEvaluator(
            applicable: { Transforms.applicable(to: $0) },
            apply: { try $0.apply($1) }
        )
    }

    var transformEvaluator: TransformEvaluator = .live
    var previewCache: PreviewCache = .shared

    private let store: Store
    private let actions: PanelActions
    private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var suppressFilterReloads = false
    @ObservationIgnored var onReload: ((ReloadScope) -> Void)?
    private var ocrTasks: [Int64: Task<Void, Never>] = [:]
    private var ocrTaskTokens: [Int64: UUID] = [:]
    var recognizeText: @Sendable (Data) async -> OCRResult = { data in
        await OCRService.recognizeText(in: data)
    }
    private var transformTask: Task<Void, Never>?
    private var transformGeneration: UInt64 = 0
    private var suppressTransformRecompute = false
    private var revealTimerTask: Task<Void, Never>?

    public init(store: Store, actions: PanelActions) {
        self.store = store
        self.actions = actions
        ClipDrag.payload = { id, uti in (try? await store.firstPayload(of: id, uti: uti))?.data }
    }

    private func withoutFilterReloads(_ body: () -> Void) {
        let previous = suppressFilterReloads
        suppressFilterReloads = true
        defer { suppressFilterReloads = previous }
        body()
    }

    public func activate() {
        hideRevealed()
        unavailableTransformId = nil
        withoutFilterReloads {
            query = ""
            selectedAppId = nil
            selectedPinboardId = nil
        }
        reload(selectTop: true, scope: .all)
    }

    public func deactivate() {
        hideRevealed()
    }

    public func clearFilters() {
        unavailableTransformId = nil
        withoutFilterReloads {
            query = ""
            selectedAppId = nil
            selectedPinboardId = nil
        }
        reload(selectTop: true, scope: .items)
    }

    public func reload(selectTop: Bool = false, scope: ReloadScope = .all) {
        runReload(selectTop: selectTop, scope: scope, debounce: .zero)
    }

    private func reloadSearch() {
        runReload(selectTop: false, scope: .items, debounce: searchDebounce)
    }

    private func runReload(selectTop: Bool, scope: ReloadScope, debounce: Duration) {
        guard !scope.isEmpty else { return }
        onReload?(scope)
        let (searchText, transformToken) = Self.splitTransformToken(query)
        reloadTask?.cancel()
        let appId = selectedAppId
        let boardId = selectedPinboardId
        let fetchItems = scope.contains(.items)
        let fetchPinboards = scope.contains(.pinboards)
        let fetchChrome = scope.contains(.chrome)
        reloadTask = Task {
            if debounce > .zero {
                try? await Task.sleep(for: debounce)
                guard !Task.isCancelled else { return }
            }
            async let fetchedApps: [SourceApp]? = fetchChrome ? (try? await store.sourceApps(limit: 12)) ?? [] : nil
            async let fetchedPinboards: [Pinboard]? = fetchPinboards ? (try? await store.pinboards()) ?? [] : nil
            async let fetchedTotal: Int? = fetchChrome ? (try? await store.count()) ?? 0 : nil
            async let fetchedBytes: Int64? = fetchChrome ? await store.storageBytes() : nil
            let newItems: [ClipListItem]? =
                fetchItems
                ? await fetch(searchText, pinboardId: boardId, sourceBundleId: appId)
                : nil
            let newApps = await fetchedApps
            let newPinboards = await fetchedPinboards
            let newTotal = await fetchedTotal
            let newBytes = await fetchedBytes
            guard !Task.isCancelled else { return }
            if let newItems { items = newItems }
            if let newApps { apps = newApps }
            if let newPinboards { pinboards = newPinboards }
            if let newTotal { totalCount = newTotal }
            if let newBytes { storageBytes = newBytes }
            if fetchChrome, let appId, !apps.contains(where: { $0.id == appId }) { selectedAppId = nil }
            if let revealed = revealedClipId, !items.contains(where: { $0.id == revealed && $0.isMasked }) {
                clearRevealState()
            }
            if fetchItems {
                if selectTop || selectedId == nil || !items.contains(where: { $0.id == selectedId }) {
                    selectedId = items.first?.id
                } else {
                    if let transformToken {
                        setActiveTransformIdSilently(transformToken)
                    } else if unavailableTransformId != nil {
                        unavailableTransformId = nil
                    }
                    scheduleTransformsForSelectedItem(applyQueryTransform: true)
                }
            }
        }
    }

    private func fetch(_ query: String, pinboardId: Int64?, sourceBundleId: String?) async -> [ClipListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty, pinboardId == nil, sourceBundleId == nil {
            return (try? await store.recent()) ?? []
        }
        return (try? await store.search(trimmed, pinboardId: pinboardId, sourceBundleId: sourceBundleId)) ?? []
    }

    nonisolated static let allTransformIds = Transforms.all.map(\.id)
    private nonisolated static let transformIds = Set(allTransformIds)
    private static let transformsById: [String: any Transform] = Dictionary(
        uniqueKeysWithValues: Transforms.all.map { ($0.id, $0) }
    )

    nonisolated static func transformTitle(for id: String) -> String? {
        Transforms.all.first { $0.id == id }?.title
    }

    nonisolated static func splitTransformToken(_ query: String) -> (String, String?) {
        var remaining: [String] = []
        var extracted: String?
        for token in query.split(whereSeparator: \.isWhitespace).map(String.init) {
            let lower = token.lowercased()
            let candidate: String?
            if lower.hasPrefix("t:") {
                candidate = String(lower.dropFirst(2))
            } else if lower.hasPrefix("transform:") {
                candidate = String(lower.dropFirst(10))
            } else {
                candidate = nil
            }
            if let candidate, transformIds.contains(candidate) {
                extracted = candidate
            } else {
                remaining.append(token)
            }
        }
        guard let extracted else { return (query, nil) }
        return (remaining.joined(separator: " "), extracted)
    }

    // MARK: Search completion

    public var completion: String? {
        let transformIds = selectedItem == nil ? Self.allTransformIds : availableTransforms.map(\.id)
        return Self.completion(for: query, apps: apps.compactMap(\.name), transforms: transformIds)
    }

    nonisolated static let filterKeys = ["type:", "app:", "pinned:", "transform:", "t:"]
    nonisolated static let kindValues = ["text", "code", "url", "image", "file", "colour", "richtext"]

    nonisolated static func completion(
        for query: String, apps: [String], transforms: [String] = allTransformIds
    ) -> String? {
        guard let last = query.split(separator: " ", omittingEmptySubsequences: false).last, !last.isEmpty else {
            return nil
        }
        let token = last.lowercased()
        func suffix(_ candidates: [String], after prefix: String) -> String? {
            candidates.first { $0.lowercased().hasPrefix(prefix) && $0.lowercased() != prefix }
                .map { String($0.dropFirst(prefix.count)) }
        }
        guard let colon = token.firstIndex(of: ":") else { return suffix(filterKeys, after: token) }
        let value = String(token[token.index(after: colon)...])
        switch token[...colon] {
        case "type:": return suffix(kindValues, after: value)
        case "app:": return suffix(apps.map { $0.split(separator: " ").first.map(String.init) ?? $0 }, after: value)
        case "t:", "transform:": return suffix(transforms, after: value)
        default: return nil
        }
    }

    public func acceptCompletion() -> Bool {
        guard let completion else { return false }
        query += completion + (completion.hasSuffix(":") ? "" : " ")
        return true
    }

    public func setQuickFilter(_ token: String) {
        query = token
        requestSearchFocus()
    }

    // MARK: Rail

    public func selectApp(_ bundleId: String?) {
        selectedAppId = (selectedAppId == bundleId) ? nil : bundleId
    }

    public func moveAppSelection(by delta: Int) {
        guard !apps.isEmpty else { return }
        let current = apps.firstIndex { $0.id == selectedAppId } ?? -1
        let next = min(max(-1, current + delta), apps.count - 1)
        selectedAppId = next < 0 ? nil : apps[next].id
    }

    // MARK: Pinboards

    public func selectPinboard(_ id: Int64?) {
        selectedPinboardId = (selectedPinboardId == id) ? nil : id
    }

    public func createPinboard(name: String, colour: String, icon: String?) {
        Task {
            _ = try? await store.createPinboard(name: name, colour: colour, icon: icon)
            reload(scope: .pinboards)
        }
    }

    public func deletePinboard(_ id: Int64) {
        let wasSelected = selectedPinboardId == id
        if wasSelected {
            withoutFilterReloads { selectedPinboardId = nil }
        }
        Task {
            try? await store.deletePinboard(id: id)
            reload(scope: wasSelected ? [.pinboards, .items] : .pinboards)
        }
    }

    public func addClip(_ clipId: Int64, toPinboard id: Int64) {
        if items.first(where: { $0.id == clipId })?.isMasked == true { return }
        Task {
            try? await store.addToPinboard(clipId: clipId, pinboardId: id)
            if selectedPinboardId == id {
                reload(scope: .items)
            }
        }
    }

    public func toggleSelectedClipInPinboard(rank: Int) {
        guard let item = selectedItem, !item.isMasked, pinboards.indices.contains(rank - 1) else { return }
        let clipId = item.id
        let boardId = pinboards[rank - 1].id
        Task {
            let member = (try? await store.pinboardIds(of: clipId))?.contains(boardId) ?? false
            if member {
                try? await store.removeFromPinboard(clipId: clipId, pinboardId: boardId)
            } else {
                try? await store.addToPinboard(clipId: clipId, pinboardId: boardId)
            }
            if selectedPinboardId == boardId {
                reload(scope: .items)
            }
        }
    }

    // MARK: Transforms & selection

    public var selectedItem: ClipListItem? {
        items.first { $0.id == selectedId }
    }

    public func isRevealed(_ id: Int64) -> Bool {
        revealedClipId == id
    }

    public func isContentHidden(for item: ClipListItem) -> Bool {
        item.isMasked && revealedClipId != item.id
    }

    public func revealSelected() {
        guard let item = selectedItem, item.isMasked else { return }
        revealedClipId = item.id
        scheduleTransformsForSelectedItem()
        scheduleRevealTimeout(for: item.id)
    }

    public func hideRevealed() {
        let hadReveal = revealedClipId != nil
        clearRevealState()
        guard hadReveal else { return }
        setActiveTransformIdSilently(nil)
        scheduleTransformsForSelectedItem()
    }

    public func toggleRevealSelected() {
        guard let item = selectedItem, item.isMasked else { return }
        if revealedClipId == item.id {
            hideRevealed()
        } else {
            revealSelected()
        }
    }

    private func clearRevealState() {
        revealTimerTask?.cancel()
        revealTimerTask = nil
        // Decoded output of a revealed secret must not outlive the reveal.
        if let revealedClipId { previewCache.invalidate(id: revealedClipId) }
        revealedClipId = nil
    }

    private func scheduleRevealTimeout(for id: Int64) {
        revealTimerTask?.cancel()
        let timeout = revealTimeout
        revealTimerTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            guard let self, self.revealedClipId == id else { return }
            self.hideRevealed()
        }
    }

    private func setActiveTransformIdSilently(_ id: String?) {
        suppressTransformRecompute = true
        activeTransformId = id
        suppressTransformRecompute = false
    }

    func waitForTransforms() async {
        await transformTask?.value
    }

    func waitForReload() async {
        await reloadTask?.value
        await transformTask?.value
    }

    private func scheduleTransformsForSelectedItem(applyQueryTransform: Bool = false) {
        transformGeneration &+= 1
        let generation = transformGeneration
        transformTask?.cancel()
        transformTask = nil

        let queryTransformToken = applyQueryTransform ? Self.splitTransformToken(query).1 : nil

        guard let item = selectedItem, !isContentHidden(for: item), item.kind != .image, item.kind != .file,
            let content = item.content, !content.isEmpty
        else {
            availableTransforms = []
            transformOutput = nil
            if activeTransformId != nil {
                setActiveTransformIdSilently(nil)
            }
            if let item = selectedItem, !isContentHidden(for: item), let queryTransformToken {
                unavailableTransformId = queryTransformToken
            } else {
                unavailableTransformId = nil
            }
            return
        }

        let itemId = item.id
        let desiredTransformId = activeTransformId
        let cachedIds = previewCache.availableTransformIds(for: itemId)

        if let cachedIds {
            let resolvedTransforms = cachedIds.compactMap { Self.transformsById[$0] }
            availableTransforms = resolvedTransforms
            applyResolvedTransforms(
                resolvedTransforms,
                item: item,
                content: content,
                generation: generation,
                desiredTransformId: desiredTransformId,
                queryTransformToken: queryTransformToken
            )
            return
        }

        availableTransforms = []
        transformOutput = nil
        let evaluator = transformEvaluator
        transformTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            let applicable = evaluator.applicable(content)
            guard !Task.isCancelled else { return }
            let targetTransform = desiredTransformId.flatMap { id in
                applicable.first { $0.id == id }
            }
            let output: TransformOutput?
            if let targetTransform {
                output = try? evaluator.apply(targetTransform, content)
            } else {
                output = nil
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self,
                    self.transformGeneration == generation,
                    self.selectedId == itemId,
                    !Task.isCancelled
                else { return }
                self.previewCache.setAvailableTransformIds(applicable.map(\.id), for: itemId)
                if let targetId = targetTransform?.id, let output {
                    self.previewCache.setTransformOutput(output, for: itemId, transformId: targetId)
                }
                self.availableTransforms = applicable
                let currentToken = applyQueryTransform ? Self.splitTransformToken(self.query).1 : nil
                if let currentToken {
                    if applicable.contains(where: { $0.id == currentToken }) {
                        self.unavailableTransformId = nil
                        if self.activeTransformId != currentToken {
                            self.setActiveTransformIdSilently(currentToken)
                        }
                        if targetTransform?.id == currentToken {
                            self.transformOutput = output
                        } else {
                            self.scheduleTransformOutput()
                        }
                    } else {
                        self.unavailableTransformId = currentToken
                        let fallback = self.defaultTransformId(for: item)
                            .flatMap { id in applicable.contains(where: { $0.id == id }) ? id : nil }
                        if self.activeTransformId != fallback {
                            self.activeTransformId = fallback
                        } else {
                            self.transformOutput = fallback == targetTransform?.id ? output : nil
                        }
                    }
                } else {
                    self.unavailableTransformId = nil
                    if let activeId = self.activeTransformId,
                        !applicable.contains(where: { $0.id == activeId })
                    {
                        self.setActiveTransformIdSilently(nil)
                        self.transformOutput = nil
                    } else {
                        self.transformOutput = output
                    }
                }
            }
        }
    }

    private func applyResolvedTransforms(
        _ resolvedTransforms: [any Transform],
        item: ClipListItem,
        content: String,
        generation: UInt64,
        desiredTransformId: String?,
        queryTransformToken: String?
    ) {
        let targetId: String?
        if let queryTransformToken {
            if resolvedTransforms.contains(where: { $0.id == queryTransformToken }) {
                unavailableTransformId = nil
                targetId = queryTransformToken
            } else {
                unavailableTransformId = queryTransformToken
                let fallback = defaultTransformId(for: item)
                targetId = fallback.flatMap { id in resolvedTransforms.contains(where: { $0.id == id }) ? id : nil }
            }
            if activeTransformId != targetId {
                setActiveTransformIdSilently(targetId)
            }
        } else {
            unavailableTransformId = nil
            if let desiredTransformId, resolvedTransforms.contains(where: { $0.id == desiredTransformId }) {
                targetId = desiredTransformId
            } else {
                if activeTransformId != nil {
                    setActiveTransformIdSilently(nil)
                }
                targetId = nil
            }
        }

        guard let targetId,
            let targetTransform = resolvedTransforms.first(where: { $0.id == targetId })
        else {
            transformOutput = nil
            return
        }
        let itemId = item.id
        if let cachedOutput = previewCache.transformOutput(for: itemId, transformId: targetId) {
            transformOutput = cachedOutput
            return
        }
        transformOutput = nil
        let evaluator = transformEvaluator
        transformTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            let output = try? evaluator.apply(targetTransform, content)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self,
                    self.transformGeneration == generation,
                    self.selectedId == itemId,
                    self.activeTransformId == targetId,
                    !Task.isCancelled
                else { return }
                if let output {
                    self.previewCache.setTransformOutput(output, for: itemId, transformId: targetId)
                }
                self.transformOutput = output
            }
        }
    }

    private func scheduleTransformOutput() {
        transformGeneration &+= 1
        let generation = transformGeneration
        transformTask?.cancel()
        transformTask = nil

        guard let targetId = activeTransformId, let item = selectedItem, !isContentHidden(for: item),
            item.kind != .image, item.kind != .file,
            let content = item.content, !content.isEmpty
        else {
            transformOutput = nil
            return
        }

        let itemId = item.id
        if let cachedOutput = previewCache.transformOutput(for: itemId, transformId: targetId) {
            transformOutput = cachedOutput
            return
        }

        guard let transform = activeTransform else {
            if previewCache.availableTransformIds(for: itemId) == nil {
                scheduleTransformsForSelectedItem()
            } else {
                transformOutput = nil
            }
            return
        }

        transformOutput = nil
        let evaluator = transformEvaluator
        transformTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            let output = try? evaluator.apply(transform, content)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self,
                    self.transformGeneration == generation,
                    self.selectedId == itemId,
                    self.activeTransformId == targetId,
                    !Task.isCancelled
                else { return }
                if let output {
                    self.previewCache.setTransformOutput(output, for: itemId, transformId: targetId)
                }
                self.transformOutput = output
            }
        }
    }

    private func resolvedTransformOutput(for item: ClipListItem) -> TransformOutput? {
        if !isContentHidden(for: item), let output = transformOutput { return output }
        guard !isContentHidden(for: item), let targetId = activeTransformId, item.kind != .image, item.kind != .file,
            let content = item.content, !content.isEmpty
        else { return nil }
        if let cached = previewCache.transformOutput(for: item.id, transformId: targetId) {
            return cached
        }
        let transform = activeTransform ?? Self.transformsById[targetId]
        guard let transform, let output = try? transformEvaluator.apply(transform, content) else { return nil }
        previewCache.setTransformOutput(output, for: item.id, transformId: targetId)
        transformOutput = output
        return output
    }

    public func imageData(for id: Int64) async -> Data? {
        let data = (try? await store.firstPayload(of: id, utis: PasteboardUTIs.imageUTIs))?.data
        if data != nil { fileClipsWithImage.insert(id) }
        return data
    }

    public func thumbnail(for id: Int64) async -> NSImage? {
        if let cached = PreviewCache.shared.thumbnail(for: id) { return cached }
        guard let data = await imageData(for: id) else { return nil }
        let cgImage = await Task.detached(priority: .utility) {
            PreviewCache.decodeDownsampledCGImage(from: data, maxPixelSize: 64)
        }.value
        let image = PreviewCache.makeImage(from: cgImage, fallbackData: data)
        if let image { PreviewCache.shared.setThumbnail(image, for: id) }
        return image
    }

    public private(set) var fileClipsWithImage: Set<Int64> = []

    public func hasImage(_ item: ClipListItem) -> Bool {
        item.kind == .image || fileClipsWithImage.contains(item.id)
    }

    public func payload(for id: Int64) async -> [(uti: String, data: Data)] {
        (try? await store.payload(of: id)) ?? []
    }

    public func payload(for id: Int64, utis: Set<String>) async -> [(uti: String, data: Data)] {
        (try? await store.payload(of: id, utis: utis)) ?? []
    }

    public var activeTransform: (any Transform)? {
        availableTransforms.first { $0.id == activeTransformId }
    }

    private func preferredTransformId(for item: ClipListItem?, queryTransformToken: String?) -> String? {
        guard let item, !isContentHidden(for: item), item.kind != .image, item.kind != .file,
            let content = item.content, !content.isEmpty
        else { return nil }
        if let queryTransformToken { return queryTransformToken }
        return defaultTransformId(for: item)
    }

    private func defaultTransformId(for item: ClipListItem? = nil) -> String? {
        guard let item = item ?? selectedItem, !isContentHidden(for: item) else { return nil }
        if renderMarkdown && selectedIsMarkdown { return "markdown" }
        if item.kind == .colour { return "colour" }
        return nil
    }

    public func toggleTransform(_ id: String) {
        unavailableTransformId = nil
        activeTransformId = (activeTransformId == id) ? nil : id
        if let revealedId = revealedClipId, revealedId == selectedId {
            scheduleRevealTimeout(for: revealedId)
        }
    }

    public func toggleHighlight() {
        highlightCode.toggle()
    }

    public func toggleOCR() {
        ocrEnabled.toggle()
        onOCRChanged?(ocrEnabled)
        if !ocrEnabled {
            cancelAllOCRTasks()
            return
        }
        guard let item = selectedItem, hasImage(item), item.ocrText == nil else { return }
        runOCR(for: item.id)
    }

    public func retryOCR(for id: Int64) {
        guard ocrEnabled else { return }
        ocrStatusByClipId.removeValue(forKey: id)
        runOCR(for: id)
    }

    private func runOCR(for id: Int64) {
        ocrTasks[id]?.cancel()
        let token = UUID()
        ocrTaskTokens[id] = token
        ocrStatusByClipId[id] = .scanning
        let recognizer = recognizeText
        ocrTasks[id] = Task { [weak self] in
            guard let self else { return }
            let image = (try? await self.store.firstPayload(of: id, utis: PasteboardUTIs.imageUTIs))?.data
            guard !Task.isCancelled, self.ocrTaskTokens[id] == token else { return }
            guard self.ocrEnabled, let image else {
                self.clearOCRTaskIfCurrent(id: id, token: token, clearScanning: true)
                return
            }
            let result = await recognizer(image)
            guard !Task.isCancelled, self.ocrTaskTokens[id] == token else { return }
            self.clearOCRTaskIfCurrent(id: id, token: token, clearScanning: true)
            switch result {
            case .text(let text):
                try? await self.store.setOCRText(text, id: id)
                self.prefs?.usedPowerFeature = true
                self.reload(scope: .items)
            case .empty:
                if self.selectedId == id { self.ocrStatusByClipId[id] = .empty }
            case .failed:
                if self.selectedId == id { self.ocrStatusByClipId[id] = .failed }
            }
        }
    }

    private func clearOCRTaskIfCurrent(id: Int64, token: UUID, clearScanning: Bool) {
        guard ocrTaskTokens[id] == token else { return }
        ocrTasks.removeValue(forKey: id)
        ocrTaskTokens.removeValue(forKey: id)
        if clearScanning, ocrStatusByClipId[id] == .scanning {
            ocrStatusByClipId.removeValue(forKey: id)
        }
    }

    private func cancelInFlightOCR(for id: Int64) {
        ocrTasks[id]?.cancel()
        ocrTasks.removeValue(forKey: id)
        ocrTaskTokens.removeValue(forKey: id)
        if ocrStatusByClipId[id] == .scanning {
            ocrStatusByClipId.removeValue(forKey: id)
        }
    }

    private func cancelAllOCRTasks() {
        for task in ocrTasks.values { task.cancel() }
        ocrTasks.removeAll()
        ocrTaskTokens.removeAll()
        ocrStatusByClipId = ocrStatusByClipId.filter { $0.value != .scanning }
    }

    private var selectedIsMarkdown: Bool {
        guard let item = selectedItem, !isContentHidden(for: item), item.kind == .code, item.content != nil else {
            return false
        }
        return previewCache.language(for: item) == .markdown
    }

    public func pasteText(_ text: String) {
        actions.pasteText(text, nil)
    }

    public func neighborItems(around id: Int64) -> [ClipListItem] {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return [] }
        var neighbors: [ClipListItem] = []
        if items.indices.contains(idx + 1) { neighbors.append(items[idx + 1]) }
        if items.indices.contains(idx - 1) { neighbors.append(items[idx - 1]) }
        return neighbors
    }

    // MARK: Keyboard & Row Actions

    public func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedId } ?? 0
        let next = min(max(0, current + delta), items.count - 1)
        selectedId = items[next].id
    }

    public func select(_ id: Int64) {
        selectedId = id
    }

    public func pasteSelected(plainText: Bool = false) {
        guard let selectedId, let item = selectedItem else { return }
        if !plainText, let output = resolvedTransformOutput(for: item) {
            prefs?.usedPowerFeature = true
            actions.pasteText(output.text, output.html)
        } else if plainText, !isContentHidden(for: item), let ocr = item.ocrText, !ocr.isEmpty {
            prefs?.usedPowerFeature = true
            actions.pasteText(ocr, nil)
        } else {
            actions.paste(selectedId, plainText)
        }
    }

    public func copyItem(_ id: Int64, plainText: Bool = false) {
        select(id)
        actions.paste(id, plainText)
    }

    public func pasteRank(_ rank: Int) {
        guard items.indices.contains(rank - 1) else { return }
        actions.paste(items[rank - 1].id, false)
    }

    public func togglePinSelected() {
        guard let id = selectedId else { return }
        togglePin(id)
    }

    public func togglePin(_ id: Int64) {
        // A clip pinned before masked clips lost pinning must still be unpinnable, or it never expires.
        guard let item = items.first(where: { $0.id == id }), item.isPinned || !item.isMasked else { return }
        let newValue = !item.isPinned
        Task {
            try? await store.setPinned(newValue, id: id)
            reload(scope: .items)
        }
    }

    public func deleteSelected() {
        guard let id = selectedId else { return }
        let index = items.firstIndex { $0.id == id } ?? 0
        let nextId =
            items.indices.contains(index + 1)
            ? items[index + 1].id
            : (index > 0 ? items[index - 1].id : nil)
        selectedId = nextId
        deleteItem(id)
    }

    public func deleteItem(_ id: Int64) {
        cancelInFlightOCR(for: id)
        ocrStatusByClipId.removeValue(forKey: id)
        previewCache.invalidate(id: id)
        let boardId = selectedPinboardId
        Task {
            if let boardId {
                try? await store.removeFromPinboard(clipId: id, pinboardId: boardId)
                reload(scope: .items)
            } else {
                try? await store.delete(id: id)
                reload(scope: [.items, .chrome])
            }
        }
    }

    public func close() {
        hideRevealed()
        actions.close()
    }

    public func openSettings() {
        hideRevealed()
        actions.close()
        actions.openSettings()
    }

    public func openUpdates() {
        hideRevealed()
        actions.close()
        actions.openUpdates()
    }
}
