import Foundation
import Testing

@testable import PanoTransforms

@Test func jsonPrettyPrintsRealAPIResponse() throws {
    let input = #"{"name":"Can","langs":["swift","kotlin"],"active":true}"#
    let json = JSONTransform()
    #expect(json.applies(to: input))
    let out = try json.apply(input).text
    #expect(out.contains("\"active\" : true"))
    #expect(out.contains("  \"swift\""))  // indented array element
    #expect(!JSONTransform().applies(to: "just text"))
}

@Test func base64DecodesRealString() throws {
    let input = "SGVsbG8sIFBhbm8h"  // "Hello, Pano!"
    let b64 = Base64Transform()
    #expect(b64.applies(to: input))
    #expect(try b64.apply(input).text == "Hello, Pano!")
    #expect(!b64.applies(to: "not base64 at all !!!"))
    #expect(!b64.applies(to: "deadbeefdeadbeef"))  // valid-looking but decodes to non-text
}

@Test func jwtDecodesRealToken() throws {
    let jwt =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
        + ".eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ"
        + ".SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    let t = JWTTransform()
    #expect(t.applies(to: jwt))
    let out = try t.apply(jwt).text
    #expect(out.contains("\"alg\""))
    #expect(out.contains("\"name\""))
    #expect(out.contains("John Doe"))
    #expect(!t.applies(to: "a.b.c"))
}

@Test func urlDecodesAndEncodes() throws {
    let url = URLTransform()
    let encoded = "https://sahibinden.com/ara?q=arac%20kiralama"
    #expect(url.applies(to: encoded))
    #expect(try url.apply(encoded).text == "https://sahibinden.com/ara?q=arac kiralama")

    let plain = "https://example.com/a b"
    #expect(url.applies(to: plain))
    #expect(try url.apply(plain).text.contains("a%20b"))
}

@Test func slugifiesTurkishTitle() throws {
    let slug = SlugTransform()
    let input = "Merhaba Dünya! Bu bir Başlık"
    #expect(slug.applies(to: input))
    #expect(try slug.apply(input).text == "merhaba-dunya-bu-bir-baslik")
    #expect(!slug.applies(to: "already-a-slug"))
}

@Test func cleansPDFPaste() throws {
    let clean = CleanTransform()
    // A PDF paste: soft hyphens, CRLF, doubled spaces, trailing space, extra blank lines.
    let input = "The qui\u{00AD}ck  brown \r\nfox   \r\n\r\n\r\njumps "
    #expect(clean.applies(to: input))
    let out = try clean.apply(input).text
    #expect(!out.contains("\u{00AD}"))
    #expect(!out.contains("  "))
    #expect(!out.contains("\r"))
    #expect(!out.contains("\n\n\n"))
    #expect(!clean.applies(to: "already clean text"))
}

@Test func colourConvertsHexToAllFormats() throws {
    let colour = ColourTransform()
    #expect(colour.applies(to: "#2A6DF0"))
    let out = try colour.apply("#2A6DF0")
    let byLabel = Dictionary(uniqueKeysWithValues: out.formats.map { ($0.label, $0.value) })
    #expect(byLabel["HEX"] == "#2A6DF0")
    #expect(byLabel["RGB"] == "rgb(42, 109, 240)")
    #expect(byLabel["HSL"] == "hsl(220, 87%, 55%)")
    #expect(byLabel["SwiftUI"]?.contains("red: 0.165") == true)
}

@Test func colourParsesRGBAndHSLAndAlpha() throws {
    let colour = ColourTransform()
    #expect(try colour.apply("rgb(42, 109, 240)").text == "#2A6DF0")
    // hsl round-trips exactly for pure colours (rounded hsl of an arbitrary hex won't).
    #expect(try colour.apply("hsl(0, 100%, 50%)").text == "#FF0000")
    #expect(try colour.apply("hsl(120, 100%, 50%)").text == "#00FF00")
    let alpha = try colour.apply("rgba(0, 0, 0, 0.5)")
    #expect(alpha.text == "#00000080")
    #expect(!colour.applies(to: "not a colour"))
    #expect(colour.applies(to: "#fff"))
}

@Test func colourStructParsesChannelsAndRejectsInvalidInputs() throws {
    let hex6 = try #require(Colour(parsing: " #2A6DF0 "))
    #expect(hex6 == Colour(r: 42, g: 109, b: 240, a: 1))

    let hex3 = try #require(Colour(parsing: "#f0a"))
    #expect(hex3 == Colour(r: 255, g: 0, b: 170, a: 1))

    let hex4 = try #require(Colour(parsing: "#f0a8"))
    #expect(hex4 == Colour(r: 255, g: 0, b: 170, a: Double(0x88) / 255))

    let hex8 = try #require(Colour(parsing: "#2A6DF080"))
    #expect(hex8 == Colour(r: 42, g: 109, b: 240, a: Double(0x80) / 255))

    let rgba = try #require(Colour(parsing: "rgba(42, 109, 240, 0.5)"))
    #expect(rgba == Colour(r: 42, g: 109, b: 240, a: 0.5))

    let hsla = try #require(Colour(parsing: "hsla(120, 100%, 50%, 0.5)"))
    #expect(hsla == Colour(r: 0, g: 255, b: 0, a: 0.5))

    #expect(ColourTransform.parseHex("#2A6DF0") == "#2A6DF0")
    #expect(ColourTransform.parseHex("rgb(42, 109, 240)") == "#2A6DF0")
    #expect(ColourTransform.parseHex("rgb(foo)") == nil)

    let invalidInputs = [
        "",
        "#",
        "#12345",
        "#GGGGGG",
        "rgb(foo)",
        "rgb(1, 2, 3) trailing",
        "rgb(1, 2, 3",
        "rgbx(1, 2, 3)",
        "rgb(1, 2, 3, foo)",
        "rgb(1, 2, 3) + rgb(4, 5, 6)",
        "rgb(nan, 0, 0)",
        "hsl(0, 100%, 50%) extra",
        "not a colour",
    ]
    for input in invalidInputs {
        #expect(Colour(parsing: input) == nil)
    }
}

@Test func registryOffersOnlyApplicable() {
    let ids = Transforms.applicable(to: "#2A6DF0").map(\.id)
    #expect(ids.contains("colour"))
    #expect(!ids.contains("json"))
}

@Test func colourMapsToNearestTailwindClass() throws {
    let colour = ColourTransform()
    let exact = try colour.apply("#3B82F6").formats  // blue-500
    #expect(exact.contains(.init("Tailwind", "blue-500")))
    let near = try colour.apply("#3B82F0").formats
    #expect(near.contains(.init("Tailwind ≈", "blue-500")))
    #expect(try colour.apply("#000").formats.contains(.init("Tailwind", "black")))
}

@Test func markdownRendersHTMLWithPlainFallback() throws {
    let md = MarkdownTransform()
    let input = "# Title\n\nSome **bold** and `code` with a [link](https://x.y).\n\n- one\n- two\n\n1. first\n"
    #expect(md.applies(to: input))
    let out = try md.apply(input)
    #expect(out.text == "Title\n\nSome bold and code with a link.\n\none\ntwo\n\nfirst")
    #expect(
        out.html
            == "<h1>Title</h1><p>Some <strong>bold</strong> and <code>code</code> with a "
            + "<a href=\"https://x.y\">link</a>.</p><ul><li><p>one</p><li><p>two</p></ul><ol><li><p>first</p></ol>")
    #expect(!md.applies(to: "plain sentence, nothing to strip"))
    #expect(!md.applies(to: "a * b"))
}

@Test func markdownAllowsOnlySafeLinkSchemes() throws {
    let md = MarkdownTransform()

    let allowed = try md.apply(
        "[http](http://example.com) [https](https://example.com) [mail](mailto:hi@example.com) "
            + "[upper](HTTPS://example.com/path)")
    let allowedHTML = try #require(allowed.html)
    #expect(allowedHTML.contains("<a href=\"http://example.com\">http</a>"))
    #expect(allowedHTML.contains("<a href=\"https://example.com\">https</a>"))
    #expect(allowedHTML.contains("<a href=\"mailto:hi@example.com\">mail</a>"))
    #expect(allowedHTML.lowercased().contains("<a href=\"https://example.com/path\">upper</a>"))

    let disallowedCases = [
        "[marker link](javascript:void(0))",
        "[mixed](JaVaScRiPt:alert(1))",
        "[data](data:text/plain;base64,SGVsbG8=)",
        "[local](file:///etc/hosts)",
        "[vb](vbscript:msgbox(1))",
        "[custom](myapp://open)",
        "[relative](/etc/hosts)",
    ]
    for input in disallowedCases {
        let out = try md.apply(input)
        let html = try #require(out.html)
        #expect(!html.contains("<a "))
        #expect(!html.contains("href="))
    }

    let escaped = try md.apply("[1 < 2 & \"3\"](javascript:void(0))")
    #expect(escaped.text == "1 < 2 & \"3\"")
    #expect(escaped.html == "<p>1 &lt; 2 &amp; &quot;3&quot;</p>")
}

// MARK: - Reference Equivalence & Benchmarks

private func referenceClean(_ text: String) -> String {
    var s = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    s = s.replacingOccurrences(of: "\u{00AD}", with: "")
    s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
    s = s.replacingOccurrences(of: " *\\n", with: "\n", options: .regularExpression)
    s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func referenceApplicableBaseline(to text: String) -> [String] {
    var ids: [String] = []
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let first = trimmed.first, first == "{" || first == "[",
        (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil
    {
        ids.append("json")
    }
    if trimmed.count >= 8, trimmed.count % 4 == 0 {
        let charset = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        if trimmed.unicodeScalars.allSatisfy(charset.contains),
            let data = Data(base64Encoded: trimmed),
            let decoded = String(data: data, encoding: .utf8),
            !decoded.isEmpty, decoded != trimmed
        {
            let printable = decoded.unicodeScalars.filter {
                !$0.properties.isDefaultIgnorableCodePoint && ($0.value >= 32 || $0 == "\n" || $0 == "\t")
            }
            if Double(printable.count) / Double(decoded.unicodeScalars.count) > 0.9 {
                ids.append("b64")
            }
        }
    }
    let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
    if segments.count == 3, segments.allSatisfy({ !$0.isEmpty }) {
        func pretty(_ s: String) -> String? {
            var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while b.count % 4 != 0 { b += "=" }
            guard let data = Data(base64Encoded: b), let obj = try? JSONSerialization.jsonObject(with: data),
                let p = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
            else { return nil }
            return String(decoding: p, as: UTF8.self)
        }
        if let h = pretty(String(segments[0])), h.contains("alg"), pretty(String(segments[1])) != nil {
            ids.append("jwt")
        }
    }
    if !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) {
        let hasPercent = trimmed.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil
        let needsEnc = CharacterSet(charactersIn: " \"<>{}|\\^`").union(.whitespaces)
        if hasPercent || (trimmed.contains("://") && trimmed.rangeOfCharacter(from: needsEnc) != nil) {
            ids.append("url")
        }
    }
    if (1...200).contains(trimmed.count), !trimmed.contains(where: \.isNewline),
        trimmed.contains(where: \.isLetter),
        SlugTransform().applies(to: text)
    {
        ids.append("slug")
    }
    let mdPattern = #"(?m)^\s{0,3}(#{1,6}\s|[-*+]\s|\d+\.\s|>\s?|```)|\*\*|__|`[^`\n]+`|\[[^\]\n]+\]\([^)\n]+\)"#
    if text.range(of: mdPattern, options: .regularExpression) != nil {
        ids.append("markdown")
    }
    if text != referenceClean(text) {
        ids.append("clean")
    }
    let lower = trimmed.lowercased()
    if lower.hasPrefix("#") || lower.hasPrefix("rgb") || lower.hasPrefix("hsl") {
        if ColourTransform().applies(to: text) {
            ids.append("colour")
        }
    }
    return ids
}

@Test func refactoredTransformsMatchReferenceAcrossEdgeCases() throws {
    let validJWT =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
        + ".eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ"
        + ".SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"

    let samples: [String] = [
        "",
        "   ",
        "\n\n",
        "already clean text",
        "already clean\n\nwith two newlines",
        "leading space",
        " leading space",
        "trailing space ",
        "\u{00A0}non-breaking leading",
        "non-breaking\u{00A0}middle",
        "soft\u{00AD}hyphen",
        "tab\there",
        "double  space",
        "space before newline \nnext",
        "line1\n\n\nline2",
        "crlf\r\nline",
        "cr\rline",
        "  {\"a\":1,\"b\":[2,3]}  \n",
        "[1, 2, 3]",
        "{not valid json",
        "[not valid json]",
        "SGVsbG8sIFBhbm8h",
        "  SGVsbG8sIFBhbm8h  \n",
        "deadbeefdeadbeef",
        "short",
        "not!base64==",
        validJWT,
        "  \(validJWT)  ",
        "a.b.c",
        "a.b.c.d",
        "https://example.com/a%20b",
        "https://example.com/a b",
        "https://example.com/100%ZZ",
        "https://example.com/clean",
        "https://example.com/multi\nline",
        "Merhaba Dünya! Bu bir Başlık",
        "already-a-slug",
        String(repeating: "a ", count: 100),  // 200 chars trimmed -> 199
        String(repeating: "a ", count: 105),  // > 200 chars
        "#fff",
        "  #2A6DF0\n",
        "#12345678",
        "#123456789",
        "RGB(42, 109, 240)",
        "HSL(120, 100%, 50%)",
        "rgba(0, 0, 0, 0.5)",
        "# Heading\n\nSome **bold** text",
        "plain sentence without markdown",
        String(repeating: "Plain paragraph line without markup.\n", count: 2000),
    ]

    let clean = CleanTransform()
    for sample in samples {
        let expectedClean = referenceClean(sample)
        #expect(clean.applies(to: sample) == (sample != expectedClean))
        #expect(try clean.apply(sample).text == expectedClean)

        let actualIds = Transforms.applicable(to: sample).map(\.id)
        let expectedIds = referenceApplicableBaseline(to: sample)
        #expect(actualIds == expectedIds)
    }
}

@Test func largeClipApplicableBenchmarkIsAtLeastFiveTimesFaster() {
    let plainLine = "This is a clean plain text line without any special formatting or extra spaces.\n"
    let plain500KB = String(repeating: plainLine, count: 6500).trimmingCharacters(in: .whitespacesAndNewlines)
    let md500KB = "# Large Document\n\n" + plain500KB

    // Warm up one-time static initialization before measuring.
    _ = referenceApplicableBaseline(to: "warmup")
    _ = Transforms.applicable(to: "warmup")

    let clock = ContinuousClock()
    var baselineTotal = Duration.zero
    var optimizedTotal = Duration.zero

    for input in [plain500KB, md500KB] {
        let baseStart = clock.now
        let baselineIds = referenceApplicableBaseline(to: input)
        baselineTotal += baseStart.duration(to: clock.now)

        let optStart = clock.now
        let optimizedIds = Transforms.applicable(to: input).map(\.id)
        optimizedTotal += optStart.duration(to: clock.now)

        #expect(optimizedIds == baselineIds)
    }

    let baselineSeconds =
        Double(baselineTotal.components.seconds) + Double(baselineTotal.components.attoseconds) / 1e18
    let optimizedSeconds =
        Double(optimizedTotal.components.seconds) + Double(optimizedTotal.components.attoseconds) / 1e18
    #expect(optimizedSeconds > 0)
    #expect(baselineSeconds / max(optimizedSeconds, 1e-9) >= 5.0)
}
