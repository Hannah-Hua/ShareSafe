import CoreVideo
import Foundation
import Vision

/// 【負責人 B】Apple Vision 本機 OCR。
final class OCRService: OCRProviding, @unchecked Sendable {

    /// TODO(B):實測 .fast 是否支援繁中;若不支援,規劃「捲動用 fast+en、靜止用 accurate+zh-Hant」雙層策略。
    var recognitionLevel: VNRequestTextRecognitionLevel = .accurate
    var languages: [String] = ["zh-Hant", "en-US"]

    private let queue = DispatchQueue(label: "sharesafe.ocr", qos: .userInitiated)

    func recognize(_ buffer: CVPixelBuffer, roi: CGRect?) async throws -> [TextLine] {
        let level = recognitionLevel
        let langs = languages
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                do { cont.resume(returning: try Self.run(buffer: buffer, roi: roi, level: level, languages: langs)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private static func run(buffer: CVPixelBuffer, roi: CGRect?,
                            level: VNRequestTextRecognitionLevel, languages: [String]) throws -> [TextLine] {
        let W = CGFloat(CVPixelBufferGetWidth(buffer))
        let H = CGFloat(CVPixelBufferGetHeight(buffer))

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = false   // Email / 電話不需要語言校正,校正反而會改壞
        request.recognitionLanguages = languages

        // 像素(左上角原點)→ Vision normalized(左下角原點)
        var region = CGRect(x: 0, y: 0, width: 1, height: 1)
        if let roi {
            let r = CGRect(x: roi.minX / W, y: 1 - roi.maxY / H, width: roi.width / W, height: roi.height / H)
            region = r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if region.isNull || region.isEmpty { return [] }
            request.regionOfInterest = region
        }

        try VNImageRequestHandler(cvPixelBuffer: buffer, options: [:]).perform([request])

        // 假設:帶 regionOfInterest 時,回傳的 boundingBox 是「相對於 ROI」的 normalized 座標。
        // TODO(B):用已知位置的測試圖寫單元測試驗證這個假設(座標轉換是最常見的 bug)。
        func toPixels(_ nb: CGRect) -> CGRect {
            let nx = region.minX + nb.minX * region.width
            let ny = region.minY + nb.minY * region.height
            let nw = nb.width * region.width
            let nh = nb.height * region.height
            return CGRect(x: nx * W, y: (1 - ny - nh) * H, width: nw * W, height: nh * H)
        }

        return (request.results ?? []).compactMap { obs -> TextLine? in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let whole = toPixels(obs.boundingBox)
            return TextLine(text: candidate.string, rect: whole) { range in
                if let box = try? candidate.boundingBox(for: range) { return toPixels(box.boundingBox) }
                return whole
            }
        }
    }
}
