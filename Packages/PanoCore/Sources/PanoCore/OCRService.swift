import Foundation
import Vision

/// Outcome of an on-device Vision OCR pass.
public enum OCRResult: Sendable, Equatable {
    case text(String)
    case empty
    case failed
}

/// Extracts text from an image with the Vision framework (docs/06-roadmap.md). Runs off the main
/// thread; the capture loop calls it on a background task after an image is stored, then writes the
/// result back so screenshots become searchable.
public enum OCRService {
    public static func recognizeText(in imageData: Data) async -> OCRResult {
        guard !imageData.isEmpty else { return .failed }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["en-US", "tr-TR"]

                let handler = VNImageRequestHandler(data: imageData, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: .failed)
                    return
                }

                let text =
                    request.results?
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: "\n") ?? ""
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: trimmed.isEmpty ? .empty : .text(text))
            }
        }
    }
}
