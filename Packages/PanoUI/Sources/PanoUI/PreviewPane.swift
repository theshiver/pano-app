import PanoStore
import PanoTransforms
import SwiftUI

struct PreviewPane: View {
    private enum RichLoadState {
        case loading
        case loaded(AttributedString)
        case failed
    }

    @Bindable var model: PanelModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlighted: (id: Int64, theme: String, result: CodeText.Result)?
    @State private var resolvedThemeColors: (theme: String, colors: CodeText.ThemeColors)?
    @State private var richState: (id: Int64, state: RichLoadState)?
    @State private var markdownRendered: (key: String, text: AttributedString)?
    @State private var chipScrollMetrics = ChipScrollMetrics()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let item = model.selectedItem {
                header(item)
                Divider()
                if let title = model.unavailableTransformTitle {
                    unavailableTransformBanner(title)
                    Divider()
                }
                body(for: item)
                Spacer(minLength: 0)
                contextualTip(for: item)
                footer
            } else {
                Spacer()
                Text(String(localized: "No selection", bundle: .module))
                    .font(Theme.rowContent)
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
    }

    private func header(_ item: ClipListItem) -> some View {
        let showChips = !model.isContentHidden(for: item)
        let hasChips =
            showChips
            && (item.isMasked || item.kind == .code || model.hasImage(item) || !model.availableTransforms.isEmpty)
        return HStack(spacing: 8) {
            Text(
                [
                    item.sourceName ?? item.sourceBundleId ?? String(localized: "Unknown", bundle: .module),
                    ClipRow.age(item.lastSeenAt),
                    kindLabel(item),
                ]
                .joined(separator: " · ")
            )
            .font(Theme.rowMeta)
            .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
            if hasChips {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        if item.isMasked {
                            chip(
                                MaskedCopy.hideTitle(),
                                active: false,
                                label: MaskedCopy.hideAccessibilityLabel(for: item.sensitivity)
                            ) {
                                model.hideRevealed()
                            }
                        }
                        if item.kind == .code {
                            chip(
                                String(localized: "Highlight", bundle: .module), active: model.highlightCode,
                                label: String(localized: "Syntax highlighting", bundle: .module)
                            ) {
                                model.toggleHighlight()
                            }
                        }
                        if model.hasImage(item) {
                            chip(
                                "OCR", active: model.ocrEnabled,
                                label: String(localized: "Read text in images", bundle: .module)
                            ) { model.toggleOCR() }
                        }
                        ForEach(model.availableTransforms, id: \.id) { transform in
                            chip(
                                transform.title, active: model.activeTransformId == transform.id,
                                label: String(localized: "\(transform.title) transform", bundle: .module)
                            ) {
                                model.toggleTransform(transform.id)
                            }
                        }
                    }
                    .frame(minWidth: chipScrollMetrics.containerWidth, alignment: .trailing)
                }
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .trailing)
                .onScrollGeometryChange(for: ChipScrollMetrics.self) { geometry in
                    ChipScrollMetrics(
                        containerWidth: geometry.containerSize.width,
                        overflowsTrailing: geometry.contentOffset.x + geometry.containerSize.width
                            < geometry.contentSize.width - 1
                    )
                } action: { _, metrics in
                    chipScrollMetrics = metrics
                }
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        if chipScrollMetrics.overflowsTrailing {
                            LinearGradient(
                                colors: [.black, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 18)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(String(localized: "Transforms", bundle: .module))
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Theme.searchHeight)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    private func kindLabel(_ item: ClipListItem) -> String {
        if item.kind == .code, model.highlightCode, let language = PreviewCache.shared.language(for: item) {
            return String(localized: "code · \(language.rawValue)", bundle: .module)
        }
        return ClipRow.kindDisplayName(item.kind)
    }

    private func chip(_ title: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.chipFont)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(active ? Theme.accent : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(
                            active
                                ? (contrast == .increased ? Color.primary.opacity(0.45) : Color.clear)
                                : Theme.chipBorder(scheme, contrast: contrast),
                            lineWidth: contrast == .increased ? 1.25 : 1
                        )
                )
                .foregroundStyle(active ? Color.white : Theme.secondary(scheme, contrast: contrast))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .pointer()
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    @ViewBuilder private func body(for item: ClipListItem) -> some View {
        if model.isContentHidden(for: item) {
            maskedCard(for: item)
        } else if item.kind == .image || item.kind == .file {
            ImagePreview(item: item, model: model)
        } else if let output = model.transformOutput, !output.formats.isEmpty {
            colourFormats(output.formats)
        } else {
            let wantsCode = wantsHighlight(item)
            let cachedCode = wantsCode ? PreviewCache.shared.highlight(for: item.id, theme: model.syntaxTheme) : nil
            let code =
                cachedCode
                ?? (wantsCode && highlighted?.id == item.id && highlighted?.theme == model.syntaxTheme
                    ? highlighted?.result : nil)
            let themeColors: CodeText.ThemeColors? =
                wantsCode
                ? (PreviewCache.shared.themeColors(for: model.syntaxTheme)
                    ?? (resolvedThemeColors?.theme == model.syntaxTheme ? resolvedThemeColors?.colors : nil))
                : nil
            let codeBackground: Color = code?.background ?? themeColors?.background ?? .clear
            let metaForeground: Color =
                (code?.foreground ?? themeColors?.foreground)?.opacity(0.7)
                ?? Theme.secondary(scheme, contrast: contrast)

            let cachedRich =
                (item.kind == .richtext && model.activeTransform == nil)
                ? PreviewCache.shared.rich(for: item.id) : nil
            let resolvedRichState = self.resolvedRichState(for: item.id, cached: cachedRich)

            let mdKey = "\(item.id)-\(model.activeTransformId ?? "")"
            let cachedMarkdown = (model.transformOutput?.html != nil) ? PreviewCache.shared.markdown(for: item.id) : nil
            let resolvedMarkdown = cachedMarkdown ?? (markdownRendered?.key == mdKey ? markdownRendered?.text : nil)

            let preview = CodeText.preview(model.transformOutput?.text ?? item.content ?? "—")

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Group {
                        if let code {
                            Text(code.text)
                        } else if model.transformOutput?.html != nil {
                            if let resolvedMarkdown {
                                Text(resolvedMarkdown)
                            } else {
                                Text(preview.text).font(Theme.previewBody)
                            }
                        } else if item.kind == .richtext, model.activeTransform == nil {
                            switch resolvedRichState {
                            case .loaded(let attributed):
                                Text(attributed)
                            case .failed:
                                Text(preview.text)
                                    .font(Theme.previewBody)
                            case .loading:
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                                    .accessibilityLabel(String(localized: "Loading rich text preview", bundle: .module))
                            }
                        } else {
                            Text(preview.text)
                                .font(Theme.previewBody)
                                .foregroundStyle(themeColors?.foreground ?? Color.primary)
                        }
                    }
                    .textSelection(.enabled)
                    if preview.cutLines > 0 {
                        Text(
                            String(
                                localized: "… \(preview.cutLines) more lines — the whole clip is copied",
                                bundle: .module)
                        )
                        .font(Theme.rowMeta)
                        .foregroundStyle(metaForeground)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .background(codeBackground)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: code != nil)
            .id(model.activeTransformId ?? "raw")
            .task(id: "theme-\(model.syntaxTheme)-\(wantsCode)") {
                guard wantsCode else { return }
                let theme = model.syntaxTheme
                if let cached = PreviewCache.shared.themeColors(for: theme) {
                    resolvedThemeColors = (theme, cached)
                    return
                }
                if let colors = await CodeText.shared.themeColors(for: theme), !Task.isCancelled {
                    PreviewCache.shared.setThemeColors(colors, for: theme)
                    resolvedThemeColors = (theme, colors)
                }
            }
            .task(id: "rich-\(item.id)") {
                guard item.kind == .richtext, PreviewCache.shared.rich(for: item.id) == nil else { return }
                richState = (item.id, .loading)
                let payload = await model.payload(for: item.id, utis: RichPreview.utis)
                guard !Task.isCancelled else { return }
                if let text = RichPreview.attributed(payload: payload) {
                    guard !Task.isCancelled else { return }
                    PreviewCache.shared.setRich(text, for: item.id)
                    richState = (item.id, .loaded(text))
                } else if !Task.isCancelled {
                    richState = (item.id, .failed)
                }
            }
            .task(id: "md-\(mdKey)") {
                guard let html = model.transformOutput?.html else { return }
                if let cached = PreviewCache.shared.markdown(for: item.id) {
                    markdownRendered = (mdKey, cached)
                    return
                }
                if let rendered = RichPreview.attributed(html: html), !Task.isCancelled {
                    PreviewCache.shared.setMarkdown(rendered, for: item.id)
                    markdownRendered = (mdKey, rendered)
                }
            }
            .task(id: "\(item.id)-\(model.syntaxTheme)-\(wantsCode)") {
                guard wantsCode, let content = item.content else { return }
                let theme = model.syntaxTheme
                if PreviewCache.shared.highlight(for: item.id, theme: theme) != nil { return }
                guard await settled() else { return }
                let (text, _) = CodeText.preview(content)
                let language = PreviewCache.shared.language(for: item)
                guard let result = await CodeText.shared.highlight(text, language: language, theme: theme) else {
                    return
                }
                if !Task.isCancelled {
                    PreviewCache.shared.setHighlight(result, for: item.id, theme: theme)
                    highlighted = (item.id, theme, result)
                }
            }
            .task(id: "prefetch-\(item.id)-\(model.syntaxTheme)") {
                try? await Task.sleep(for: .milliseconds(70))
                guard !Task.isCancelled else { return }
                for neighbor in model.neighborItems(around: item.id) {
                    guard !Task.isCancelled else { return }
                    guard !neighbor.isMasked else { continue }
                    if neighbor.kind == .richtext, PreviewCache.shared.rich(for: neighbor.id) == nil {
                        let payload = await model.payload(for: neighbor.id, utis: RichPreview.utis)
                        if let text = RichPreview.attributed(payload: payload), !Task.isCancelled {
                            PreviewCache.shared.setRich(text, for: neighbor.id)
                        }
                    } else if model.highlightCode, neighbor.kind == .code, let content = neighbor.content,
                        PreviewCache.shared.highlight(for: neighbor.id, theme: model.syntaxTheme) == nil
                    {
                        let (text, _) = CodeText.preview(content)
                        let language = PreviewCache.shared.language(for: neighbor)
                        if let res = await CodeText.shared.highlight(
                            text, language: language, theme: model.syntaxTheme
                        ), !Task.isCancelled {
                            PreviewCache.shared.setHighlight(res, for: neighbor.id, theme: model.syntaxTheme)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func contextualTip(for item: ClipListItem) -> some View {
        if let prefs = model.prefs {
            if model.hasImage(item), let ocr = item.ocrText, !ocr.isEmpty, !prefs.ocrTipDismissed {
                tipBanner(
                    String(
                        localized:
                            "Text indexed on-device — search any word inside this image, or press ⇧⏎ to copy text.",
                        bundle: .module)
                ) {
                    prefs.ocrTipDismissed = true
                }
            } else if model.activeTransform == nil,
                model.availableTransforms.contains(where: { ["json", "jwt", "b64"].contains($0.id) }),
                !prefs.transformTipDismissed
            {
                tipBanner(
                    String(
                        localized: "Tip: type t:json, t:jwt, or t:b64 in the search field to transform on the fly.",
                        bundle: .module)
                ) {
                    prefs.transformTipDismissed = true
                }
            }
        }
    }

    private func unavailableTransformBanner(_ title: String) -> some View {
        let message = String(localized: "\(title) does not apply to this clip.", bundle: .module)
        return HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Theme.brandAccent)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .lineLimit(2)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.subtleFill(scheme, contrast: contrast))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }

    private func tipBanner(_ message: String, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb")
                .font(.system(size: 11))
                .foregroundStyle(Theme.brandAccent)
            Text(message)
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            Spacer(minLength: 4)
            Button(String(localized: "Got it", bundle: .module), action: onDismiss)
                .font(Theme.rowMeta)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .pointer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.subtleFill(scheme, contrast: contrast))
    }

    private func wantsHighlight(_ item: ClipListItem) -> Bool {
        model.highlightCode && model.activeTransform == nil && item.kind == .code && item.content != nil
    }

    private func resolvedRichState(for id: Int64, cached: AttributedString?) -> RichLoadState {
        if let cached { return .loaded(cached) }
        if let richState, richState.id == id { return richState.state }
        return .loading
    }

    private func colourFormats(_ formats: [TransformOutput.Format]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let hex = formats.first(where: { $0.label == "HEX" })?.value {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: hex) ?? .gray)
                    .frame(height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                Theme.border(scheme, contrast: contrast),
                                lineWidth: contrast == .increased ? 1.25 : 0.5
                            )
                    )
                    .accessibilityLabel(String(localized: "Colour swatch \(hex)", bundle: .module))
            }
            ForEach(formats) { format in
                Button {
                    model.pasteText(format.value)
                } label: {
                    HStack {
                        Text(format.label)
                            .font(Theme.rowMeta)
                            .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                            .frame(width: 68, alignment: .leading)
                        Text(format.value).font(Theme.previewBody).textSelection(.enabled)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointer()
                .accessibilityLabel(String(localized: "Copy \(format.label) \(format.value)", bundle: .module))
            }
        }
        .padding(14)
    }

    private func maskedCard(for item: ClipListItem) -> some View {
        let title = MaskedCopy.previewTitle(for: item.sensitivity)
        let explanation = MaskedCopy.previewBody(for: item)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.brandAccent)
                    .accessibilityHidden(true)
                Text(title)
                    .font(Theme.rowContent.weight(.semibold))
            }
            Text(explanation)
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                model.revealSelected()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "eye")
                        .font(.system(size: 11, weight: .medium))
                        .accessibilityHidden(true)
                    Text(MaskedCopy.revealTitle())
                        .font(Theme.chipFont.weight(.medium))
                    Text("⌘R")
                        .font(Theme.chipFont)
                        .foregroundStyle(Color.white.opacity(0.8))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.accent))
                .foregroundStyle(Color.white)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .pointer()
            .accessibilityLabel(MaskedCopy.revealAccessibilityLabel(for: item.sensitivity))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.10 : 0.08), lineWidth: 0.5)
        )
        .padding(14)
    }

    private var footer: some View {
        HStack {
            Text(hint)
                .font(Theme.chipFont)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            Spacer()
            if !model.autoPasteActive {
                Text(String(localized: "then ⌘V in your app", bundle: .module))
                    .font(Theme.chipFont)
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private static let settleDelay = Duration.milliseconds(45)

    private func settled() async -> Bool {
        try? await Task.sleep(for: Self.settleDelay)
        return !Task.isCancelled
    }

    private var hint: String {
        let item = model.selectedItem
        if let item, item.isMasked {
            return MaskedCopy.footerHint(
                isRevealed: model.isRevealed(item.id),
                hasActiveTransform: model.activeTransform != nil,
                inPinboard: model.selectedPinboardId != nil,
                autoPasteActive: model.autoPasteActive
            )
        }
        if (item?.kind == .image || item?.kind == .file), let ocr = item?.ocrText, !ocr.isEmpty {
            return model.autoPasteActive
                ? String(localized: "⏎ paste image · ⇧⏎ paste text · ⌘P pin", bundle: .module)
                : String(localized: "⏎ copy image · ⇧⏎ copy text · ⌘P pin", bundle: .module)
        }
        if model.activeTransform != nil {
            return model.autoPasteActive
                ? String(localized: "⏎ paste transformed · ⇧⏎ raw · ⌘P pin", bundle: .module)
                : String(localized: "⏎ copy transformed · ⇧⏎ raw · ⌘P pin", bundle: .module)
        }
        if model.selectedPinboardId != nil {
            return model.autoPasteActive
                ? String(localized: "⏎ paste · ⇧⏎ raw · ⌘P pin · ⌘⌫ remove from board", bundle: .module)
                : String(localized: "⏎ copy · ⇧⏎ raw · ⌘P pin · ⌘⌫ remove from board", bundle: .module)
        }
        return model.autoPasteActive
            ? String(localized: "⏎ paste · ⇧⏎ raw · ⌘P pin · ⌘⌫ delete", bundle: .module)
            : String(localized: "⏎ copy · ⇧⏎ raw · ⌘P pin · ⌘⌫ delete", bundle: .module)
    }
}

private struct ChipScrollMetrics: Equatable, Sendable {
    var containerWidth: CGFloat = 0
    var overflowsTrailing = false
}

private struct ImagePreview: View {
    let item: ClipListItem
    let model: PanelModel
    @State private var image: NSImage?
    @State private var loaded = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let resolved = PreviewCache.shared.image(for: item.id) ?? image {
                        Image(nsImage: resolved)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 280)
                            .accessibilityLabel(String(localized: "Copied image", bundle: .module))
                    } else if loaded {
                        Text(item.content ?? String(localized: "File", bundle: .module))
                            .font(Theme.previewBody)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(14)

                if loaded || PreviewCache.shared.image(for: item.id) != nil,
                    model.hasImage(item), model.ocrEnabled
                {
                    if let ocr = item.ocrText, !ocr.isEmpty {
                        Divider()
                        Text(ocr)
                            .font(Theme.rowMeta)
                            .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .accessibilityLabel(String(localized: "Extracted image text", bundle: .module))
                    } else if let status = model.ocrStatus(for: item.id) {
                        Divider()
                        ocrStatusView(status)
                    }
                }
            }
        }
        .task(id: item.id) {
            if let cached = PreviewCache.shared.image(for: item.id) {
                image = cached
                loaded = true
                return
            }
            loaded = false
            image = nil
            if let data = await model.imageData(for: item.id) {
                let cgImage = await Task.detached(priority: .userInitiated) {
                    PreviewCache.decodeDownsampledCGImage(from: data, maxPixelSize: 1600)
                }.value
                if !Task.isCancelled,
                    let decoded = PreviewCache.makeImage(from: cgImage, fallbackData: data)
                {
                    PreviewCache.shared.setImage(decoded, for: item.id)
                    image = decoded
                }
            }
            if !Task.isCancelled { loaded = true }
        }
    }

    @ViewBuilder private func ocrStatusView(_ status: OCRStatus) -> some View {
        switch status {
        case .scanning:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(String(localized: "Scanning text…", bundle: .module))
                    .font(Theme.rowMeta)
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Scanning text in image", bundle: .module))
        case .empty:
            Text(String(localized: "No text found in image", bundle: .module))
                .font(Theme.rowMeta)
                .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .accessibilityLabel(String(localized: "No text found in image", bundle: .module))
        case .failed:
            HStack(spacing: 8) {
                Text(String(localized: "Couldn't read text from image", bundle: .module))
                    .font(Theme.rowMeta)
                    .foregroundStyle(Theme.secondary(scheme, contrast: contrast))
                Spacer(minLength: 8)
                Button(String(localized: "Retry", bundle: .module)) {
                    model.retryOCR(for: item.id)
                }
                .font(Theme.chipFont)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .focusable(false)
                .pointer()
                .accessibilityLabel(String(localized: "Retry reading text from image", bundle: .module))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }
}

extension Color {
    init?(hex: String) {
        var s = hex
        s.removeFirst()
        guard s.allSatisfy(\.isHexDigit), s.count == 6 || s.count == 8 else { return nil }
        func v(_ start: Int) -> Double {
            let i = s.index(s.startIndex, offsetBy: start)
            let j = s.index(i, offsetBy: 2)
            return Double(Int(s[i..<j], radix: 16) ?? 0) / 255
        }
        self.init(
            .sRGB, red: v(0), green: v(2), blue: v(4),
            opacity: s.count == 8 ? v(6) : 1
        )
    }
}
