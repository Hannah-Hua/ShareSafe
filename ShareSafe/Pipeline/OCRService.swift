import CoreVideo
import Foundation
import Vision

/// 【負責人 B】Apple Vision 本機 OCR。
final class OCRService: OCRProviding, @unchecked Sendable {

    /// 實測(macOS 26):.fast 只支援 en/fr/it/de/es/pt,**不支援繁中**;.accurate 支援 zh-Hant。
    /// 規則裡的 Email、電話、身分證、長數字全是 ASCII,fast+en 就讀得到;中文只影響自訂關鍵字。
    /// 雙層策略(給 FrameGate):
    ///   • 捲動中新露出的條狀區域:可用 .fast(只會用 en-US),但只有在 `fastIsSafe(keywords:)` 為 true 時
    ///   • 靜止畫面 / 有中文關鍵字:一律 .accurate + zh-Hant
    /// 實測數據見 Tools/OCRServiceSelfTest。
    var recognitionLevel: VNRequestTextRecognitionLevel = .accurate
    var languages: [String] = ["zh-Hant", "en-US"]

    private let queue = DispatchQueue(label: "sharesafe.ocr", qos: .userInitiated)

    static func supportedLanguages(for level: VNRequestTextRecognitionLevel) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        return (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
    }

    /// 實際送進 Vision 的語言:過濾掉目前 level 不支援的(例如 .fast 的 zh-Hant),全被濾掉時退回 en-US。
    var effectiveLanguages: [String] {
        let supported = Set(Self.supportedLanguages(for: recognitionLevel))
        let kept = languages.filter(supported.contains)
        return kept.isEmpty ? ["en-US"] : kept
    }

    /// 自訂關鍵字全是 ASCII 時,.fast 才不會漏掉關鍵字(.fast 讀不出中文)。
    static func fastIsSafe(keywords: [String]) -> Bool {
        keywords.allSatisfy { $0.unicodeScalars.allSatisfy(\.isASCII) }
    }

    func recognize(_ buffer: CVPixelBuffer, roi: CGRect?) async throws -> [TextLine] {
        let level = recognitionLevel
        let langs = effectiveLanguages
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

        // 帶 regionOfInterest 時,回傳的 boundingBox 是「相對於 ROI」的 normalized 座標
        // (已由 Tools/OCRServiceSelfTest 用已知位置的合成圖驗證,改這段請重跑)。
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
