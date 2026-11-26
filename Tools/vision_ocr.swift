// 洩漏檢查器用的獨立 OCR 小工具(不依賴 ShareSafe 主程式碼)。
// 用法: vision_ocr <image> [<image> ...]
// 每張圖輸出一行 JSON: {"file": "...", "lines": [{"text": "...", "box": [x,y,w,h]}]}
// box 為 0~1 normalized、左上角原點。
import AppKit
import Foundation
import Vision

func recognize(_ path: String) -> [String: Any] {
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return ["file": path, "error": "cannot load image", "lines": []]
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.recognitionLanguages = ["zh-Hant", "en-US"]
    do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) }
    catch { return ["file": path, "error": "\(error)", "lines": []] }

    let lines: [[String: Any]] = (request.results ?? []).compactMap { obs in
        guard let top = obs.topCandidates(1).first else { return nil }
        let b = obs.boundingBox
        return ["text": top.string, "box": [b.minX, 1 - b.maxY, b.width, b.height]]
    }
    return ["file": path, "lines": lines]
}

for path in CommandLine.arguments.dropFirst() {
    let obj = recognize(path)
    if let data = try? JSONSerialization.data(withJSONObject: obj),
       let s = String(data: data, encoding: .utf8) {
        print(s)
        fflush(stdout)
    }
}
