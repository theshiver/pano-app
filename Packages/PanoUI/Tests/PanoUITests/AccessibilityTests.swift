import Foundation
import SwiftUI
import Testing

@testable import PanoStore
@testable import PanoUI

private func makeClip(
    kind: Clip.Kind = .text,
    content: String? = "Hello",
    isPinned: Bool = false,
    isMasked: Bool = false
) -> ClipListItem {
    ClipListItem(
        id: 1,
        kind: kind,
        content: content,
        sourceBundleId: "com.apple.Notes",
        sourceName: "Notes",
        isPinned: isPinned,
        isMasked: isMasked,
        sensitivity: isMasked ? .secret : .none,
        copyCount: 1,
        lastSeenAt: Date(),
        ocrText: nil
    )
}

@Test func clipRowVoiceOverLabelBoundsMultilinePinnedRichText() {
    let longFirstLine = String(repeating: "a", count: 240)
    let item = makeClip(
        kind: .richtext,
        content: "\(longFirstLine)\nSecond line should not be spoken",
        isPinned: true
    )

    let preview = ClipRow.previewLine(for: item)
    #expect(preview.count == 200)
    #expect(!preview.contains("\n"))

    let label = ClipRow.accessibilityText(for: item, metadata: "Notes · now")
    #expect(label == "rich text, \(String(repeating: "a", count: 200)), pinned, Notes · now")
    #expect(!label.contains("richtext"))
    #expect(!label.contains("Second line"))
}

@Test func clipRowVoiceOverLabelHandlesMaskedAndPlaceholderClips() {
    let masked = makeClip(kind: .text, content: "s3cr3t-token", isPinned: false, isMasked: true)
    let maskedLabel = ClipRow.accessibilityText(for: masked, metadata: "not stored · 1Password · now")
    #expect(maskedLabel == "text, hidden, not stored · 1Password · now")
    #expect(!maskedLabel.contains("s3cr3t-token"))
    #expect(!maskedLabel.contains("pinned"))

    let image = makeClip(kind: .image, content: nil, isPinned: false)
    #expect(ClipRow.accessibilityText(for: image, metadata: "Preview · 2m") == "image, Image, Preview · 2m")

    let file = makeClip(kind: .file, content: "", isPinned: true)
    #expect(ClipRow.accessibilityText(for: file, metadata: "Finder · 5m") == "file, File, pinned, Finder · 5m")
}

@Test func clipRowAccessibleKindUsesReadableNames() {
    #expect(ClipRow.accessibleKind(.text) == "text")
    #expect(ClipRow.accessibleKind(.richtext) == "rich text")
    #expect(ClipRow.accessibleKind(.code) == "code")
    #expect(ClipRow.accessibleKind(.url) == "URL")
    #expect(ClipRow.accessibleKind(.colour) == "colour")
    #expect(ClipRow.accessibleKind(.image) == "image")
    #expect(ClipRow.accessibleKind(.file) == "file")
}

@Test func pinboardOptionsExposeHumanReadableLabels() {
    #expect(!PinboardRail.colours.isEmpty)
    for option in PinboardRail.colours {
        #expect(!option.accessibilityLabel.contains("#"))
        #expect(option.accessibilityLabel == "Colour \(option.name)")
    }
    #expect(PinboardRail.colours.first?.accessibilityLabel == "Colour Coral")

    #expect(!PinboardRail.icons.isEmpty)
    for option in PinboardRail.icons {
        #expect(option.accessibilityLabel == "Icon \(option.name)")
    }
    let boltOption = PinboardRail.icons.first { $0.symbol == "bolt" }
    #expect(boltOption?.accessibilityLabel == "Icon Lightning bolt")
}

@Test func themeHighContrastStrengthensTextBordersAndFills() {
    let env = EnvironmentValues()

    let lightStandard = Theme.secondary(.light, contrast: .standard).resolve(in: env)
    let lightIncreased = Theme.secondary(.light, contrast: .increased).resolve(in: env)
    #expect(lightIncreased.red < lightStandard.red)
    #expect(lightIncreased.green < lightStandard.green)
    #expect(lightIncreased.blue < lightStandard.blue)

    let darkStandard = Theme.secondary(.dark, contrast: .standard).resolve(in: env)
    let darkIncreased = Theme.secondary(.dark, contrast: .increased).resolve(in: env)
    #expect(darkIncreased.red > darkStandard.red)
    #expect(darkIncreased.green > darkStandard.green)
    #expect(darkIncreased.blue > darkStandard.blue)

    for scheme in [ColorScheme.light, ColorScheme.dark] {
        #expect(
            Theme.subtleFill(scheme, contrast: .increased).resolve(in: env).opacity
                > Theme.subtleFill(scheme, contrast: .standard).resolve(in: env).opacity
        )
        #expect(
            Theme.border(scheme, contrast: .increased).resolve(in: env).opacity
                > Theme.border(scheme, contrast: .standard).resolve(in: env).opacity
        )
        #expect(
            Theme.chipBorder(scheme, contrast: .increased).resolve(in: env).opacity
                > Theme.chipBorder(scheme, contrast: .standard).resolve(in: env).opacity
        )
        #expect(
            Theme.selectionFill(scheme, contrast: .increased).resolve(in: env).opacity
                > Theme.selectionFill(scheme, contrast: .standard).resolve(in: env).opacity
        )
    }

    #expect(Theme.selectionBorder(.standard).resolve(in: env).opacity == 0)
    #expect(Theme.selectionBorder(.increased).resolve(in: env).opacity > 0)
    #expect(Theme.selectionLineWidth(.increased) > Theme.selectionLineWidth(.standard))
}
