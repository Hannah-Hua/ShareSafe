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
///     (日期也會被列進來,只是診斷,不影響遮蔽)
///
/// 只在 FrameGate actor 內使用,所以不需要自己的鎖。
final class FrameGateDiagnostics: @unchecked Sendable {
    private let limit: Int
    private var pairs = 0, verifies = 0, suspects = 0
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
        guard let dir = prepared(), verifies < limit else { return }
        verifies += 1
        Self.writePNG(frame.buffer, to: "\(dir)/verify-\(frame.seq).png")
        let obj: [String: Any] = [
            "seq": frame.seq, "note": note,
            "masks": masks.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] },
            "lines": lines.map { line in
                ["text": line.text, "x": line.rect.minX, "y": line.rect.minY, "w": line.rect.width, "h": line.rect.height,
                 "masked": masks.contains { m in m.intersects(line.rect) }]
            },
        ]
        Self.writeJSON(obj, to: "\(dir)/verify-\(frame.seq).json")
    }

    func dumpSuspects(_ frame: CapturedFrame, lines: [TextLine], masks: [CGRect]) {
        guard let dir = prepared(), suspects < limit * 2 else { return }
        let found = Self.suspectLines(lines, masks: masks)
        guard !found.isEmpty else { return }
        suspects += 1
        Self.writePNG(frame.buffer, to: "\(dir)/suspect-\(frame.seq).png")
        let obj: [String: Any] = [
            "seq": frame.seq,
            "suspects": found.map { ["text": $0.text, "x": $0.rect.minX, "y": $0.rect.minY, "w": $0.rect.width, "h": $0.rect.height] },
            "lines": lines.map { line in
                ["text": line.text, "y": line.rect.minY, "h": line.rect.height,
                 "masked": masks.contains { m in m.intersects(line.rect) }]
            },
        ]
        Self.writeJSON(obj, to: "\(dir)/suspect-\(frame.seq).json")
    }

    static func suspectLines(_ lines: [TextLine], masks: [CGRect]) -> [TextLine] {
        lines.filter { l in
            let digits = l.text.filter(\.isNumber).count
            let looks = l.text.contains("@") || l.text.contains("+88") || digits >= 8
            return looks && !masks.contains { $0.intersects(l.rect) }
        }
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
