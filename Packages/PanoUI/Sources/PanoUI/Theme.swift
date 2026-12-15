import SwiftUI

public enum Theme {
    public static let accent = Color(red: 0x2A / 255, green: 0x6D / 255, blue: 0xF0 / 255)
    public static let brandAccent = Color(red: 0xD4 / 255, green: 0x82 / 255, blue: 0x0A / 255)
    public static let warmSand = Color(red: 0xF2 / 255, green: 0xE2 / 255, blue: 0xD4 / 255)
    public static let slateInk = Color(red: 0x2E / 255, green: 0x31 / 255, blue: 0x3A / 255)

    // Geometry (points)
    public static let windowWidth: CGFloat = 820
    public static let windowHeight: CGFloat = 480
    public static let minWindowWidth: CGFloat = 720
    public static let minWindowHeight: CGFloat = 380
    public static let cornerRadius: CGFloat = 13
    public static let railWidth: CGFloat = 56
    public static let listWidth: CGFloat = 310
    public static let searchHeight: CGFloat = 44
    public static let statusHeight: CGFloat = 26
    public static let rowCorner: CGFloat = 7
    public static let dotSize: CGFloat = 22

    // Type
    public static let rowContent = Font.system(size: 12.5)
    public static let rowMeta = Font.system(size: 10.5, design: .monospaced)
    public static let searchFont = Font.system(size: 13.5)
    public static let previewBody = Font.system(size: 11.5, design: .monospaced)
    public static let chipFont = Font.system(size: 10.5, design: .monospaced)

    static func secondary(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        if contrast == .increased {
            return scheme == .dark
                ? Color(white: 0.84)
                : Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x40 / 255)
        }
        return scheme == .dark
            ? Color(white: 0.64)
            : Color(red: 0x66 / 255, green: 0x66 / 255, blue: 0x6C / 255)
    }

    static func subtleFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        if contrast == .increased {
            return scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
        }
        return scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    static func border(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        if contrast == .increased {
            return scheme == .dark ? Color.white.opacity(0.42) : Color.black.opacity(0.38)
        }
        return scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    static func chipBorder(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        secondary(scheme, contrast: contrast).opacity(contrast == .increased ? 0.75 : 0.35)
    }

    static func selectionFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Color {
        if contrast == .increased {
            return accent.opacity(scheme == .dark ? 0.40 : 0.22)
        }
        return accent.opacity(scheme == .dark ? 0.28 : 0.14)
    }

    static func selectionBorder(_ contrast: ColorSchemeContrast = .standard) -> Color {
        contrast == .increased ? accent : .clear
    }

    static func selectionLineWidth(_ contrast: ColorSchemeContrast = .standard) -> CGFloat {
        contrast == .increased ? 2.5 : 1.75
    }
}
