import AppKit
import Foundation
import PanoTransforms
import SwiftUI
import Testing

@testable import PanoStore
@testable import PanoUI

private func makeClipItem(id: Int64, content: String?) -> ClipListItem {
    ClipListItem(
        id: id,
        kind: .colour,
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

private func srgbComponents(of color: Color) throws -> (r: Double, g: Double, b: Double, a: Double) {
    let resolved = try #require(NSColor(color).usingColorSpace(.sRGB))
    return (
        Double(resolved.redComponent),
        Double(resolved.greenComponent),
        Double(resolved.blueComponent),
        Double(resolved.alphaComponent)
    )
}

@Test func colorInitializersUseSharedColourParser() throws {
    let direct = Color(Colour(r: 42, g: 109, b: 240, a: 0.5))
    let directRGB = try srgbComponents(of: direct)
    #expect(abs(directRGB.r - 42.0 / 255.0) < 0.001)
    #expect(abs(directRGB.g - 109.0 / 255.0) < 0.001)
    #expect(abs(directRGB.b - 240.0 / 255.0) < 0.001)
    #expect(abs(directRGB.a - 0.5) < 0.001)

    let parsedHex = try #require(Color(hex: "#2A6DF080"))
    let hexRGB = try srgbComponents(of: parsedHex)
    #expect(abs(hexRGB.r - 42.0 / 255.0) < 0.001)
    #expect(abs(hexRGB.g - 109.0 / 255.0) < 0.001)
    #expect(abs(hexRGB.b - 240.0 / 255.0) < 0.001)
    #expect(abs(hexRGB.a - 128.0 / 255.0) < 0.001)

    let parsedHSL = try #require(Color(parsing: "hsla(0, 100%, 50%, 0.5)"))
    let hslRGB = try srgbComponents(of: parsedHSL)
    #expect(abs(hslRGB.r - 1.0) < 0.001)
    #expect(abs(hslRGB.g - 0.0) < 0.001)
    #expect(abs(hslRGB.b - 0.0) < 0.001)
    #expect(abs(hslRGB.a - 0.5) < 0.001)

    #expect(Color(hex: "") == nil)
    #expect(Color(hex: "#") == nil)
    #expect(Color(hex: "#12345") == nil)
    #expect(Color(parsing: "rgb(foo)") == nil)
}

@MainActor
@Test func pinboardRailColoursAllParse() {
    for option in PinboardRail.colours {
        #expect(Color(hex: option.hex) != nil)
    }
}

@MainActor
@Test func previewCacheSwatchColorParsesDirectly() throws {
    let cache = PreviewCache()

    let hexSwatch = try #require(cache.swatchColor(for: makeClipItem(id: 1, content: "#E6563D")))
    let hexRGB = try srgbComponents(of: hexSwatch)
    #expect(abs(hexRGB.r - 230.0 / 255.0) < 0.001)
    #expect(abs(hexRGB.g - 86.0 / 255.0) < 0.001)
    #expect(abs(hexRGB.b - 61.0 / 255.0) < 0.001)
    #expect(abs(hexRGB.a - 1.0) < 0.001)

    let rgbSwatch = try #require(cache.swatchColor(for: makeClipItem(id: 2, content: "rgba(0, 255, 0, 0.5)")))
    let rgbComponents = try srgbComponents(of: rgbSwatch)
    #expect(abs(rgbComponents.r - 0.0) < 0.001)
    #expect(abs(rgbComponents.g - 1.0) < 0.001)
    #expect(abs(rgbComponents.b - 0.0) < 0.001)
    #expect(abs(rgbComponents.a - 0.5) < 0.001)

    let hslSwatch = try #require(cache.swatchColor(for: makeClipItem(id: 3, content: "hsl(240, 100%, 50%)")))
    let hslComponents = try srgbComponents(of: hslSwatch)
    #expect(abs(hslComponents.r - 0.0) < 0.001)
    #expect(abs(hslComponents.g - 0.0) < 0.001)
    #expect(abs(hslComponents.b - 1.0) < 0.001)

    #expect(cache.swatchColor(for: makeClipItem(id: 4, content: "rgb(foo)")) == nil)
    #expect(cache.swatchColor(for: makeClipItem(id: 5, content: nil)) == nil)
}
