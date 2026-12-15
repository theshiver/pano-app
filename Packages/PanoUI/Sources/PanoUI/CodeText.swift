import AppKit
import Highlightr
import PanoTransforms
import SwiftUI

/// Syntax-highlights code with Highlightr (highlight.js via JavaScriptCore — ADR 0007). Runs on its
/// own actor so a 3000-line clip never stalls the panel: the preview shows plain text at once and
/// swaps in the highlighted result when it lands. The engine (a JSContext) lives on that actor.
actor CodeText {
    static let shared = CodeText()
    private let highlightr = Highlightr()

    struct ThemeColors: Sendable {
        /// The theme's own background, applied behind the code so a dark theme stays readable on a
        /// light system (and vice versa) instead of clashing with the panel material.
        var background: Color
        /// Default foreground paired with `background` so uncached code never renders dark-on-dark
        /// or light-on-light while syntax highlighting settles.
        var foreground: Color
    }

    struct Result: Sendable {
        var text: AttributedString
        var background: Color
        var foreground: Color
    }

    /// Only this much of a clip is highlighted and laid out; the preview is a glance, the paste is
    /// whole. Beyond it the preview says how much was cut.
    static let previewLineLimit = 300

    static func preview(_ code: String) -> (text: String, cutLines: Int) {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > previewLineLimit else { return (code, 0) }
        return (lines.prefix(previewLineLimit).joined(separator: "\n"), lines.count - previewLineLimit)
    }

    /// The theme currently loaded into the engine. `setTheme(to:)` parses the theme's CSS and
    /// rebuilds its attribute table, so calling it per highlight — that is, per arrow key — is what
    /// made moving quickly through the list feel sticky. It only has to run when the theme changes.
    private var appliedTheme: String?
    private var cachedThemeColors: [String: ThemeColors] = [:]

    func themeColors(for theme: String) -> ThemeColors? {
        if let cached = cachedThemeColors[theme] { return cached }
        guard let highlightr = applyThemeIfNeeded(theme) else { return nil }
        let colors = computeThemeColors(from: highlightr)
        cachedThemeColors[theme] = colors
        return colors
    }

    func highlight(_ code: String, language: CodeHighlighter.Language?, theme: String) -> Result? {
        guard let highlightr = applyThemeIfNeeded(theme) else { return nil }
        let colors: ThemeColors
        if let cached = cachedThemeColors[theme] {
            colors = cached
        } else {
            let computed = computeThemeColors(from: highlightr)
            cachedThemeColors[theme] = computed
            colors = computed
        }
        guard let attributed = highlightr.highlight(code, as: language.map(Self.hljsName), fastRender: true) else {
            return nil
        }
        return Result(
            text: AttributedString(attributed),
            background: colors.background,
            foreground: colors.foreground
        )
    }

    private func applyThemeIfNeeded(_ theme: String) -> Highlightr? {
        guard let highlightr else { return nil }
        if appliedTheme != theme {
            highlightr.setTheme(to: theme)
            highlightr.theme.setCodeFont(.monospacedSystemFont(ofSize: 11.5, weight: .regular))
            appliedTheme = theme
        }
        return highlightr
    }

    private func computeThemeColors(from highlightr: Highlightr) -> ThemeColors {
        let bgNS: NSColor = highlightr.theme.themeBackgroundColor
        let sample = highlightr.highlight("a", as: "plaintext", fastRender: true)
        let fgNS: NSColor =
            Self.defaultForegroundColor(in: sample)
            ?? Self.contrastingForeground(for: bgNS)
        return ThemeColors(background: Color(nsColor: bgNS), foreground: Color(nsColor: fgNS))
    }

    private static func defaultForegroundColor(in attributed: NSAttributedString?) -> NSColor? {
        guard let attributed, attributed.length > 0 else { return nil }
        return attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    private static func contrastingForeground(for background: NSColor) -> NSColor {
        guard let rgb = background.usingColorSpace(.sRGB) else { return .labelColor }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance < 0.5 ? NSColor(white: 0.88, alpha: 1) : NSColor(white: 0.15, alpha: 1)
    }

    /// Maps our language guess to highlight.js's language identifiers.
    private static func hljsName(_ language: CodeHighlighter.Language) -> String {
        switch language {
        case .shell: return "bash"
        case .html: return "xml"
        default: return language.rawValue
        }
    }
}
