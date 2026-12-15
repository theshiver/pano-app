import AppKit
import Foundation
import PanoStore

/// Polls the general pasteboard's `changeCount` and records new copies (docs/02-architecture.md).
/// There is no change notification API, so a 0.5 s timer is the mechanism; idle cost is a single
/// integer read and no entitlement is required.
public actor CaptureEngine {
    struct SourceApp: Sendable {
        let bundleId: String?
        let name: String?
    }

    private let store: Store
    private let interval: Duration
    private var exclusions: [String: ExcludedApp]
    private var lastChangeCount: Int
    private var task: Task<Void, Never>?
    private var deactivationObserver: (any NSObjectProtocol)?
    private var paused = false
    private var ocrEnabled = false
    private var maskSecrets = false  // Settings default: off
    private var onChange: (@Sendable () -> Void)?

    public init(
        store: Store,
        exclusions: [ExcludedApp] = [],
        interval: Duration = .milliseconds(500)
    ) {
        self.store = store
        self.exclusions = Dictionary(
            exclusions.map { ($0.bundleId, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        self.interval = interval
        self.lastChangeCount = NSPasteboard.general.changeCount
    }

    public init(
        store: Store,
        excludedBundleIds: Set<String>,
        interval: Duration = .milliseconds(500)
    ) {
        self.init(
            store: store,
            exclusions: excludedBundleIds.map { ExcludedApp(bundleId: $0, displayName: $0) },
            interval: interval
        )
    }

    public func setExclusions(_ apps: [ExcludedApp]) {
        exclusions = Dictionary(apps.map { ($0.bundleId, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    public func setExcludedBundleIds(_ ids: Set<String>) {
        setExclusions(ids.map { ExcludedApp(bundleId: $0, displayName: $0) })
    }

    /// While paused, the loop keeps running but records nothing; new copies are ignored until
    /// resumed. Resuming does not back-fill what was copied while paused.
    public func setPaused(_ value: Bool) {
        paused = value
        lastChangeCount = NSPasteboard.general.changeCount
    }

    /// OCR runs only when enabled (Settings; off by default because the first Vision request is
    /// expensive). Toggling it does not re-scan existing clips.
    public func setOCREnabled(_ value: Bool) {
        ocrEnabled = value
    }

    /// Secret detection (API keys, JWTs, card/IBAN numbers → masked, short retention). Settings.
    public func setMaskSecrets(_ value: Bool) {
        maskSecrets = value
    }

    /// Called after the history changes (a new clip, or OCR text written back), so an open panel can
    /// refresh. Runs on the caller's thread; the app hops to the main actor.
    public func setOnChange(_ callback: @escaping @Sendable () -> Void) {
        onChange = callback
    }

    public func start() {
        guard task == nil else { return }
        deactivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleId = app?.bundleIdentifier
            let name = app?.localizedName
            Task {
                await self.handleApplicationDeactivation(bundleId: bundleId, name: name)
            }
        }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: self?.interval ?? .milliseconds(500))
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        if let observer = deactivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            deactivationObserver = nil
        }
    }

    /// One poll: returns the inserted clip id when a new copy was recorded, nil otherwise.
    /// Exposed so a test can drive a single tick deterministically instead of waiting on the timer.
    @discardableResult
    public func tick() async -> Int64? {
        await tick(fallbackSource: nil)
    }

    /// Immediately checks the pasteboard when an application deactivates, attributing any unseen
    /// copy to the deactivating app when `org.nspasteboard.source` is absent.
    @discardableResult
    func handleApplicationDeactivation(bundleId: String?, name: String?) async -> Int64? {
        let fallback: SourceApp?
        if bundleId != nil || name != nil {
            fallback = SourceApp(bundleId: bundleId, name: name)
        } else {
            fallback = nil
        }
        return await tick(fallbackSource: fallback)
    }

    private func tick(fallbackSource: SourceApp?) async -> Int64? {
        guard !paused else { return nil }
        let pb = NSPasteboard.general
        let change = pb.changeCount
        guard change != lastChangeCount else { return nil }
        lastChangeCount = change

        guard let input = Self.read(pb, fallbackSource: fallbackSource) else { return nil }
        let rule = input.sourceBundleId.flatMap { exclusions[$0] }
        if let rule, rule.excludesAllKinds { return nil }
        guard let capture = CaptureBuilder.build(input, maskSecrets: maskSecrets) else { return nil }
        if let rule, rule.excludes(capture.kind) { return nil }
        guard let id = try? await store.insert(capture) else { return nil }
        scheduleOCR(for: capture, id: id)
        onChange?()
        return id
    }

    /// Kicks OCR onto a detached task for image clips and writes the recognised text back through
    /// the store, so screenshots become searchable without blocking the capture loop.
    private func scheduleOCR(for capture: ClipCapture, id: Int64) {
        guard ocrEnabled else { return }
        let imageData = capture.representations.first { PasteboardUTIs.imageUTIs.contains($0.uti) }?.data
        guard let imageData else { return }
        let store = store
        let onChange = onChange
        Task.detached(priority: .utility) {
            guard case .text(let text) = await OCRService.recognizeText(in: imageData) else { return }
            try? await store.setOCRText(text, id: id)
            onChange?()
        }
    }

    /// Reads the current pasteboard into a plain value. Flattens every item's representations into
    /// one ordered list (Maccy merges multi-item copies the same way), applying
    /// `PasteboardUTIs.filteredUTIs(from:)` before reading bytes so concealed and transient items
    /// never expose payload bytes.
    private static func read(_ pb: NSPasteboard, fallbackSource: SourceApp? = nil) -> CaptureBuilder.Input? {
        guard let items = pb.pasteboardItems else { return nil }
        let rawTypes = items.flatMap { $0.types.map(\.rawValue) }
        guard let allowed = PasteboardUTIs.filteredUTIs(from: rawTypes) else { return nil }
        let allowedSet = Set(allowed)

        var utis: [String] = []
        var data: [String: Data] = [:]
        for item in items {
            for type in item.types {
                let uti = type.rawValue
                guard allowedSet.contains(uti), data[uti] == nil else { continue }
                if let bytes = item.data(forType: type) {
                    utis.append(uti)
                    data[uti] = bytes
                }
            }
        }
        // A Finder file copy carries only a file URL, the name and an icon — no bitmap. If the file
        // is an image, read it through the pasteboard's security-scoped URL (a plain URL from the
        // file-url bytes is not sandbox-accessible) and add a PNG so it previews and pastes as an
        // image, not just as a file.
        if data.keys.allSatisfy({ !PasteboardUTIs.imageUTIs.contains($0) }),
            let (uti, bytes) = Self.imageBytesFromFileURLs(on: pb)
        {
            utis.append(uti)
            data[uti] = bytes
        }

        guard !utis.isEmpty else { return nil }

        let sourceBundleId: String?
        let sourceName: String?
        if let explicitBundleId = Self.sourceBundleId(from: items) {
            sourceBundleId = explicitBundleId
            sourceName = Self.resolveAppName(for: explicitBundleId)
        } else if let fallbackSource {
            sourceBundleId = fallbackSource.bundleId
            sourceName = fallbackSource.name ?? fallbackSource.bundleId.flatMap(Self.resolveAppName(for:))
        } else {
            let app = NSWorkspace.shared.frontmostApplication
            sourceBundleId = app?.bundleIdentifier
            sourceName = app?.localizedName
        }

        return CaptureBuilder.Input(
            utis: utis, data: data,
            sourceBundleId: sourceBundleId, sourceName: sourceName
        )
    }

    /// Reads the optional `org.nspasteboard.source` UTF-8 bundle identifier, ignoring blank values.
    private static func sourceBundleId(from items: [NSPasteboardItem]) -> String? {
        let sourceType = NSPasteboard.PasteboardType(PasteboardUTIs.source)
        for item in items {
            guard let data = item.data(forType: sourceType),
                let raw = String(data: data, encoding: .utf8)
            else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private static func resolveAppName(for bundleId: String) -> String? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
            let name = running.localizedName, !name.isEmpty
        {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            let name = FileManager.default.displayName(atPath: url.path)
            if !name.isEmpty { return name }
            return url.deletingPathExtension().lastPathComponent
        }
        return nil
    }

    /// Reads the raw bytes of the first image file among the pasteboard's file URLs, through the
    /// security-scoped resource so the sandbox grants access. No decode/re-encode — a large JPG is
    /// stored as-is (fast, small), and only decoded lazily by the preview when it is selected.
    private static func imageBytesFromFileURLs(on pb: NSPasteboard) -> (uti: String, data: Data)? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
            let url = urls.first(where: { imageUTI(for: $0) != nil }),
            let uti = imageUTI(for: url)
        else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bytes = try? Data(contentsOf: url) else { return nil }
        return (uti, bytes)
    }

    private static func imageUTI(for url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return "public.jpeg"
        case "png": return "public.png"
        case "gif": return "com.compuserve.gif"
        case "heic", "heif": return "public.heic"
        case "tiff", "tif": return "public.tiff"
        case "webp": return "public.webp"
        case "bmp": return "com.microsoft.bmp"
        default: return nil
        }
    }
}
