import AppKit
import Foundation
import Testing

@testable import PanoCore

/// Renders known text into a PNG and checks Vision reads it back. Uses a large, high-contrast
/// string so the assertion is stable.
@Test(
    "recognises rendered text",
    .enabled(if: ProcessInfo.processInfo.environment["PANO_OCR"] != nil)
)
func recognisesRenderedText() async throws {
    let png = renderPNG("PANO OCR 2026")
    let text = await OCRService.recognizeText(in: png)
    #expect(text != nil)
    #expect(text?.uppercased().contains("PANO") == true)
}

@Test(
    "returns nil for image without text",
    .enabled(if: ProcessInfo.processInfo.environment["PANO_OCR"] != nil)
)
func returnsNilForImageWithoutText() async throws {
    let blank = renderPNG("")
    #expect(await OCRService.recognizeText(in: blank) == nil)
}

private func renderPNG(_ string: String) -> Data {
    let width = 400
    let height = 100
    guard
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let context = NSGraphicsContext(bitmapImageRep: rep)
    else { return Data() }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.boldSystemFont(ofSize: 44), .foregroundColor: NSColor.black,
    ]
    (string as NSString).draw(at: NSPoint(x: 12, y: 28), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:]) ?? Data()
}
