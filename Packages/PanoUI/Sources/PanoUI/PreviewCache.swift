import AppKit
import ImageIO
import PanoStore
import PanoTransforms
import SwiftUI

private struct BoundedCache<Key: Hashable, Value> {
    private var dict: [Key: Value] = [:]
    private var order: [Key] = []
    let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    func value(for key: Key) -> Value? {
        dict[key]
    }

    mutating func insert(_ value: Value, for key: Key) {
        dict[key] = value
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > limit {
            let evicted = order.removeFirst()
            dict.removeValue(forKey: evicted)
        }
    }

    mutating func removeValue(forKey key: Key) {
        dict.removeValue(forKey: key)
        order.removeAll { $0 == key }
    }

    mutating func removeAll(where shouldRemove: (Key) -> Bool) {
        var kept: [Key] = []
        kept.reserveCapacity(order.count)
        for key in order {
            if shouldRemove(key) {
                dict.removeValue(forKey: key)
            } else {
                kept.append(key)
            }
        }
        order = kept
    }

    mutating func removeAll() {
        dict.removeAll()
        order.removeAll()
    }
}

@MainActor
public final class PreviewCache {
    public static let shared = PreviewCache()

    init() {}

    private struct HighlightKey: Hashable {
        let id: Int64
        let theme: String
    }
    private var themeColorsByName: [String: CodeText.ThemeColors] = [:]

    private var richTexts = BoundedCache<Int64, AttributedString>(limit: 40)
    private var highlights = BoundedCache<HighlightKey, CodeText.Result>(limit: 40)
    private var markdownTexts = BoundedCache<Int64, AttributedString>(limit: 40)
    private var images = BoundedCache<Int64, NSImage>(limit: 30)
    private var thumbnails = BoundedCache<Int64, NSImage>(limit: 120)
    private var languages = BoundedCache<Int64, CodeHighlighter.Language?>(limit: 400)
    private var swatches = BoundedCache<Int64, Color?>(limit: 400)

    private var availableTransformIds = BoundedCache<Int64, [String]>(limit: 200)

    private struct TransformOutputKey: Hashable {
        let id: Int64
        let transformId: String
    }
    private var transformOutputs = BoundedCache<TransformOutputKey, TransformOutput>(limit: 40)

    private var appIcons: [String: NSImage] = [:]

    func rich(for id: Int64) -> AttributedString? {
        richTexts.value(for: id)
    }

    func setRich(_ value: AttributedString, for id: Int64) {
        richTexts.insert(value, for: id)
    }

    func highlight(for id: Int64, theme: String) -> CodeText.Result? {
        highlights.value(for: HighlightKey(id: id, theme: theme))
    }

    func setHighlight(_ value: CodeText.Result, for id: Int64, theme: String) {
        highlights.insert(value, for: HighlightKey(id: id, theme: theme))
        themeColorsByName[theme] = CodeText.ThemeColors(background: value.background, foreground: value.foreground)
    }

    func themeColors(for theme: String) -> CodeText.ThemeColors? {
        themeColorsByName[theme]
    }

    func setThemeColors(_ value: CodeText.ThemeColors, for theme: String) {
        themeColorsByName[theme] = value
    }

    func markdown(for id: Int64) -> AttributedString? {
        markdownTexts.value(for: id)
    }

    func setMarkdown(_ value: AttributedString, for id: Int64) {
        markdownTexts.insert(value, for: id)
    }

    func image(for id: Int64) -> NSImage? {
        images.value(for: id)
    }

    func setImage(_ value: NSImage, for id: Int64) {
        images.insert(value, for: id)
    }

    func thumbnail(for id: Int64) -> NSImage? {
        thumbnails.value(for: id)
    }

    func setThumbnail(_ value: NSImage, for id: Int64) {
        thumbnails.insert(value, for: id)
    }

    func language(for item: ClipListItem) -> CodeHighlighter.Language? {
        if let cached = languages.value(for: item.id) { return cached }
        let detected = item.content.flatMap { CodeHighlighter.detectLanguage(String($0.prefix(4000))) }
        languages.insert(detected, for: item.id)
        return detected
    }

    func swatchColor(for item: ClipListItem) -> Color? {
        if let cached = swatches.value(for: item.id) { return cached }
        let color: Color? = item.content.flatMap { ColourTransform.parseHex($0) }.flatMap { Color(hex: $0) }
        swatches.insert(color, for: item.id)
        return color
    }

    func availableTransformIds(for id: Int64) -> [String]? {
        availableTransformIds.value(for: id)
    }

    func setAvailableTransformIds(_ ids: [String], for id: Int64) {
        availableTransformIds.insert(ids, for: id)
    }

    func transformOutput(for id: Int64, transformId: String) -> TransformOutput? {
        transformOutputs.value(for: TransformOutputKey(id: id, transformId: transformId))
    }

    func setTransformOutput(_ value: TransformOutput, for id: Int64, transformId: String) {
        transformOutputs.insert(value, for: TransformOutputKey(id: id, transformId: transformId))
    }

    func appIcon(for bundleId: String) -> NSImage {
        if let cached = appIcons[bundleId] { return cached }
        let icon: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            icon = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        appIcons[bundleId] = icon
        return icon
    }

    public func invalidate(id: Int64) {
        richTexts.removeValue(forKey: id)
        markdownTexts.removeValue(forKey: id)
        images.removeValue(forKey: id)
        thumbnails.removeValue(forKey: id)
        languages.removeValue(forKey: id)
        swatches.removeValue(forKey: id)
        highlights.removeAll { $0.id == id }
        availableTransformIds.removeValue(forKey: id)
        transformOutputs.removeAll { $0.id == id }
    }

    public func clearAll() {
        richTexts.removeAll()
        highlights.removeAll()
        markdownTexts.removeAll()
        images.removeAll()
        thumbnails.removeAll()
        languages.removeAll()
        swatches.removeAll()
        availableTransformIds.removeAll()
        transformOutputs.removeAll()
    }

    nonisolated static func decodeDownsampledCGImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    static func makeImage(from cgImage: CGImage?, fallbackData: Data) -> NSImage? {
        if let cgImage {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return NSImage(data: fallbackData)
    }
}
