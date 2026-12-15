import Foundation

/// Sample clips offered during onboarding so first-run users can try JSON transforms, colour
/// swatches, and screenshot OCR right away. Relies on `Store.insertAll` deduplication so seeding
/// stays idempotent even if the user already copied something before completing onboarding.
public enum StarterSamples {
    public static let jsonSampleContent =
        #"{"service":"pano","localOnly":true,"ocr":true,"transforms":["json","jwt","b64"]}"#
    public static let colourSampleContent = "#E6563D"

    public static func makeCaptures(sampleImagePNG: Data?) -> [ClipCapture] {
        var samples: [ClipCapture] = [
            ClipCapture(
                kind: .code,
                content: jsonSampleContent,
                representations: [
                    .init(uti: "public.utf8-plain-text", data: Data(jsonSampleContent.utf8))
                ],
                sourceBundleId: "com.apple.Terminal",
                sourceName: "Terminal"
            ),
            ClipCapture(
                kind: .colour,
                content: colourSampleContent,
                representations: [.init(uti: "public.utf8-plain-text", data: Data(colourSampleContent.utf8))],
                sourceBundleId: "com.apple.Safari",
                sourceName: "Safari"
            ),
        ]

        if let sampleImagePNG {
            samples.append(
                ClipCapture(
                    kind: .image,
                    content: nil,
                    representations: [.init(uti: "public.png", data: sampleImagePNG)],
                    sourceBundleId: "com.apple.dt.Xcode",
                    sourceName: "Xcode"
                )
            )
        }

        return samples
    }

    @discardableResult
    public static func seed(into store: Store, sampleImagePNG: Data?, now: Date = Date()) async throws -> [Int64] {
        let samples = makeCaptures(sampleImagePNG: sampleImagePNG)
        return try await store.insertAll(samples, now: now)
    }
}
