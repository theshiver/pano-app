import PanoStore
import Testing

@testable import PanoCore

@Test func classifiesColour() {
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "#FF8800") == .colour)
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "#fff") == .colour)
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "rgb(255, 136, 0)") == .colour)
}

@Test func classifiesURL() {
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "https://pano.app/docs") == .url)
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "not a url just words") == .text)
}

@Test func fileBeatsAccompanyingText() {
    // Finder puts the filename on the pasteboard as text alongside the file URL; file wins.
    let utis: Set = ["public.file-url", "public.utf8-plain-text"]
    #expect(ClipClassifier.kind(utis: utis, text: "photo.jpg") == .file)
}

@Test func classifiesImageAndRichTextAndText() {
    #expect(ClipClassifier.kind(utis: ["public.png"], text: nil) == .image)
    #expect(ClipClassifier.kind(utis: ["public.rtf", "public.utf8-plain-text"], text: "bold") == .richtext)
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "hello") == .text)
}

@Test func classifiesCodeConservatively() {
    let js = "function add(a, b) {\n  return a + b;\n}"
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: js) == .code)
    // Prose is not code.
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "Let me know if that works for you.") == .text)
    // JSON stays text (its transform handles it), not code.
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "{\"a\": 1, \"b\": 2}") == .text)
}

@Test func codeFromEditorWithRichTextIsStillCode() {
    // IDEs put RTF/HTML on the pasteboard next to the plain code.
    let java = "public Response load() {\n  return new Response(x);\n}"
    #expect(ClipClassifier.kind(utis: ["public.rtf", "public.html", "public.utf8-plain-text"], text: java) == .code)
    // Plain rich text (prose) stays richtext.
    #expect(ClipClassifier.kind(utis: ["public.rtf", "public.utf8-plain-text"], text: "just bold prose") == .richtext)
}

@Test func markdownSourceIsCodeAndProseAboutSQLIsNot() {
    let md = "# Findings\n\n- Repos: `services`, `admin`\n- Symptom: update from where the public class was\n"
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: md) == .code)
    let prose = "Please update the ticket from where we left it, and select the class you want."
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: prose) == .text)
    #expect(ClipClassifier.kind(utis: ["public.utf8-plain-text"], text: "SELECT id FROM users WHERE x = 1;") == .code)
}

@Test func classifiesUppercaseColoursAndRejectsLongHashStrings() {
    let utis: Set = ["public.utf8-plain-text"]
    #expect(ClipClassifier.kind(utis: utis, text: "RGB(255, 136, 0)") == .colour)
    #expect(ClipClassifier.kind(utis: utis, text: "RGBA(255, 136, 0, 0.5)") == .colour)
    #expect(ClipClassifier.kind(utis: utis, text: "HSL(210, 50%, 40%)") == .colour)
    #expect(ClipClassifier.kind(utis: utis, text: "HSLA(210, 50%, 40%, 0.8)") == .colour)
    #expect(ClipClassifier.kind(utis: utis, text: "RGB(255, 136, 0") == .text)
    let longHash = "#" + String(repeating: "a", count: 100_000)
    #expect(ClipClassifier.kind(utis: utis, text: longHash) == .text)
}

@Test func urlGuardsHandleCaseInsensitiveSchemesAndOversizedStrings() {
    let utis: Set = ["public.utf8-plain-text"]
    #expect(ClipClassifier.kind(utis: utis, text: "HTTPS://pano.app/docs") == .url)
    #expect(ClipClassifier.kind(utis: utis, text: "MAILTO:hello@pano.app") == .url)
    let oversizedURL = "https://pano.app/" + String(repeating: "a", count: 10_000)
    #expect(ClipClassifier.kind(utis: utis, text: oversizedURL) == .text)
}

@Test func markdownDoesNotMatchTwiceOnSameLineAndHandlesCRLF() {
    let utis: Set = ["public.utf8-plain-text"]
    #expect(ClipClassifier.kind(utis: utis, text: "- - single line with repeated list marker") == .text)
    #expect(ClipClassifier.kind(utis: utis, text: "# Heading\r\n- Bullet item") == .code)
}

@Test func classifiesLargeClipsAccurately() {
    let utis: Set = ["public.utf8-plain-text"]

    let paragraph = "The quick brown fox jumps over the lazy dog in a quiet afternoon meadow.\n"
    let largePlainText = String(repeating: paragraph, count: 15_000)
    #expect(ClipClassifier.kind(utis: utis, text: largePlainText) == .text)

    var objectLines: [String] = ["{"]
    for i in 0..<2_500 {
        let comma = i + 1 < 2_500 ? "," : ""
        objectLines.append("  \"item_\(i)\": {\"id\": \(i), \"active\": true}\(comma)")
    }
    objectLines.append("}")
    let largeJSONObject = objectLines.joined(separator: "\n")
    #expect(largeJSONObject.utf8.count > 65_536)
    #expect(ClipClassifier.kind(utis: utis, text: largeJSONObject) == .text)

    var arrayLines: [String] = ["["]
    for i in 0..<2_500 {
        let comma = i + 1 < 2_500 ? "," : ""
        arrayLines.append("  {\"id\": \(i), \"label\": \"entry-\(i)\"}\(comma)")
    }
    arrayLines.append("]")
    let largeJSONArray = arrayLines.joined(separator: "\n")
    #expect(largeJSONArray.utf8.count > 65_536)
    #expect(ClipClassifier.kind(utis: utis, text: largeJSONArray) == .text)

    let largeMarkdown = "# Release Notes\n\n- Improved performance\n" + largePlainText
    #expect(ClipClassifier.kind(utis: utis, text: largeMarkdown) == .code)

    let largeCode = "func compute(_ value: Int) -> Int {\n    return value * 2\n}\n" + largePlainText
    #expect(ClipClassifier.kind(utis: utis, text: largeCode) == .code)

    // Multi-byte UTF-8 characters straddling the 8,192-byte scan boundary must slice cleanly.
    let multiByteText = String(repeating: "こんにちは世界🚀", count: 1_000)
    #expect(ClipClassifier.kind(utis: utis, text: multiByteText) == .text)

    // Oversized brace-delimited code (> 64 KB) must still classify as code, not JSON.
    let largeBraceCode = "{\n  let value = 42;\n  return value;\n" + largePlainText + "\n}"
    #expect(largeBraceCode.utf8.count > 65_536)
    #expect(ClipClassifier.kind(utis: utis, text: largeBraceCode) == .code)
}
