import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// FrameGate 的診斷輸出:只在設了環境變數 `SHARESAFE_DUMP_DIR` 時才會寫檔,平常完全不動作。
/// 用途:漏遮時事後對照「那一幀實際是什麼畫面、OCR 讀到什麼、哪些行有被遮」。
/// 輸出的 PNG 是完整的分享畫面,含未遮蔽的內容,用完請刪掉資料夾,不要上傳或 commit。
///
///   - `noest-<seq>-a-prev.png` / `-b-cur.png`:位移估計失敗(或殘差太大)的前後幀
///   - `verify-<seq>.png/.json`:整幀驗證時的畫面、OCR 讀到的每一行與是否被遮
///   - `suspect-<seq>.png/.json`:長得像敏感資料(有 @、+88、8 位以上數字)卻沒被任何遮蔽框蓋到的行
///     (日期也會被列進來,只是診斷,不影響遮蔽)。同一行文字只存一次;json 另含 masks(當時所有遮蔽框)
///
/// 只在 FrameGate actor 內使用,所以不需要自己的鎖。
final class FrameGateDiagnostics: @unchecked Sendable {
    private let limit: Int
    private var pairs = 0, verifies = 0, suspects = 0
    /// 已經存過的可疑文字:同一行(例如終端機提示符 hannah@...)反覆出現只存一次,不然額度很快被它用完
    private var seenSuspectTexts = Set<String>()
    private let dir: String? = ProcessInfo.processInfo.environment["SHARESAFE_DUMP_DIR"]

    init(limit: Int) { self.limit = limit }

    var isEnabled: Bool { dir != nil }

    func dumpPair(_ prev: CapturedFrame, _ cur: CapturedFrame, tag: String) {
        guard let dir = prepared(), pairs < limit else { return }
        pairs += 1
        Self.writePNG(prev.buffer, to: "\(dir)/\(tag)-\(cur.seq)-a-prev.png")
        Self.writePNG(cur.buffer, to: "\(dir)/\(tag)-\(cur.seq)-b-cur.png")
    }

    func dumpVerify(_ frame: CapturedFrame, lines: [TextLine], masks: [CGRect], note: String) {
        // 只存「畫面裡有疑似敏感內容」的幀:開頭的提示符、空畫面不該用掉額度(12/2 實測 12 張全被開頭用完,
        // 後面漏遮的那幾秒完全沒存到)
        guard let dir = prepared(), verifies < limit * 12, Self.hasCandidate(lines) else { return }
        verifies += 1
        Self.writePNG(frame.buffer, to: "\(dir)/verify-\(frame.seq).png")
        let obj: [String: Any] = [
            "seq": frame.seq, "note": note,
            "masks": masks.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] },
            "lines": lines.map { line in
                ["text": line.text, "x": line.rect.minX, "y": line.rect.minY, "w": line.rect.width, "h": line.rect.height,
                 "masked": Self.isMasked(line.rect, by: masks)]
            },
        ]
        Self.writeJSON(obj, to: "\(dir)/verify-\(frame.seq).json")
    }

    func dumpSuspects(_ frame: CapturedFrame, lines: [TextLine], masks: [CGRect]) {
        guard let dir = prepared(), suspects < limit * 5 else { return }
        let found = Self.suspectLines(lines, masks: masks)
        // 只看「沒存過的文字」;全都存過就跳過這一幀
        let fresh = found.filter { !seenSuspectTexts.contains(Self.suspectKey($0.text)) }
        guard !fresh.isEmpty else { return }
        for l in found { seenSuspectTexts.insert(Self.suspectKey(l.text)) }
        suspects += 1
        Self.writePNG(frame.buffer, to: "\(dir)/suspect-\(frame.seq).png")
        let obj: [String: Any] = [
            "seq": frame.seq,
            "suspects": found.map { ["text": $0.text, "x": $0.rect.minX, "y": $0.rect.minY, "w": $0.rect.width, "h": $0.rect.height] },
            "masks": masks.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] },
            "lines": lines.map { line in
                ["text": line.text, "x": line.rect.minX, "y": line.rect.minY, "w": line.rect.width, "h": line.rect.height,
                 "masked": Self.isMasked(line.rect, by: masks)]
            },
        ]
        Self.writeJSON(obj, to: "\(dir)/suspect-\(frame.seq).json")
    }

    /// 去重用的鍵:去掉空白與全形/半形括號等雜訊,讓 OCR 每次略有不同的同一行視為同一行
    static func suspectKey(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(60))
    }

    /// 這一行有沒有被「自己的」遮蔽框蓋到:框要碰到這一行,而且框的垂直中心落在這一行的高度內。
    /// 只用「碰到」會被相鄰行的框(外擴約 3px、行距只有二十幾 px)誤判成已遮,實測 12/2 dump 因此漏掉
    /// 「03-782-4896 被讀成 93-782-4896 而沒遮」這種真正的漏遮。
    static func isMasked(_ lineRect: CGRect, by masks: [CGRect]) -> Bool {
        masks.contains { $0.intersects(lineRect) && $0.midY >= lineRect.minY && $0.midY <= lineRect.maxY }
    }

    /// 長得像敏感資料的行:有 @、+88,或 8 位以上數字
    static func looksSensitive(_ text: String) -> Bool {
        // 12/2:log 每行的時間(21:00:18)、百分比(12%)、版本(v4.0.0)加起來就超過 8 位數字,
        // 53 張 suspect 裡 40 多張是這種雜訊,所以先去掉再數
        let stripped = text.replacingOccurrences(of: #"\d{1,2}:\d{2}(:\d{2})?|\d+%|[vV]\d+(\.\d+)+"#, with: "", options: .regularExpression)
        return text.contains("@") || text.contains("+88") || stripped.filter(\.isNumber).count >= 8
    }

    /// 終端機提示符(hannah@...)含 @ 但不是目標,不算候選
    static func hasCandidate(_ lines: [TextLine]) -> Bool {
        lines.contains { looksSensitive($0.text) && !$0.text.lowercased().contains("macbook") }
    }

    static func suspectLines(_ lines: [TextLine], masks: [CGRect]) -> [TextLine] {
        lines.filter { looksSensitive($0.text) && !isMasked($0.rect, by: masks) }
    }

    private func prepared() -> String? {
        guard let dir else { return nil }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func writeJSON(_ obj: [String: Any], to path: String) {
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    private static func writePNG(_ buffer: CVPixelBuffer, to path: String) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
