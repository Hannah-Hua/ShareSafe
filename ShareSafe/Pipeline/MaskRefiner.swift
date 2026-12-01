import CoreGraphics
import CoreVideo
import Foundation

/// 【負責人 B】把 Vision 給的遮蔽框縮到「剛好蓋住那幾個字」。
///
/// Vision 的 `boundingBox(for:)` 對一小段字串只給估計值,左右常吃到隔壁字。
/// 做法:在框附近找出底色,把「跟底色差很多」的像素當成墨水,依空白欄切出一個個字形,
/// 只保留主要落在原框內的字形,再取它們的外框 + padding。
///
/// 安全原則(寧可多遮):
///   • 找不到墨水、底色不明顯(照片、漸層)→ 原框不動
///   • 字形只要有 35% 以上落在原框內就整個保留(黏在一起的字會一起遮,不會被切掉)
///   • 結果一定包含原框內所有被保留字形的墨水
enum MaskRefiner {

    /// 墨水與底色的亮度差門檻(0~255)
    static let inkThreshold = 48
    /// 底色至少要佔取樣區的比例,否則視為背景太複雜,不縮
    static let minBackgroundShare = 0.45
    /// 字形落在原框內的比例達到這個值就保留
    static let keepOverlap = 0.35

    /// rect、回傳值都是像素、左上角原點。buffer 必須是 32BGRA。
    static func refine(_ rect: CGRect, in buffer: CVPixelBuffer, padding: CGFloat = 2) -> CGRect {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return rect }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return rect }
        let image = LumaView(base: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                             width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        return refine(rect, in: image, padding: padding) ?? rect
    }

    struct LumaView {
        let base: UnsafePointer<UInt8>
        let bytesPerRow: Int
        let width: Int
        let height: Int

        func luma(_ x: Int, _ y: Int) -> Int {
            let p = base + y * bytesPerRow + x * 4          // B, G, R, A
            return (Int(p[2]) * 299 + Int(p[1]) * 587 + Int(p[0]) * 114) / 1000
        }
    }

    static func refine(_ rect: CGRect, in img: LumaView, padding: CGFloat) -> CGRect? {
        let bounds = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        let box = rect.intersection(bounds).integral
        guard !box.isNull, box.width >= 2, box.height >= 2 else { return nil }

        // 左右多看一個框高,才知道被框切到的字形真正的寬度
        let scan = box.insetBy(dx: -box.height, dy: 0).intersection(bounds).integral
        let x0 = Int(scan.minX), x1 = Int(scan.maxX), y0 = Int(box.minY), y1 = Int(box.maxY)

        // 底色 = 取樣區最常見的亮度(16 階)
        var hist = [Int](repeating: 0, count: 16)
        for y in y0..<y1 { for x in x0..<x1 { hist[img.luma(x, y) >> 4] += 1 } }
        let total = (x1 - x0) * (y1 - y0)
        guard let mode = hist.indices.max(by: { hist[$0] < hist[$1] }),
              Double(hist[mode]) / Double(total) >= minBackgroundShare else { return nil }
        // 用最常見那一階的實際平均亮度當底色
        var sum = 0, n = 0
        for y in y0..<y1 { for x in x0..<x1 { let l = img.luma(x, y); if l >> 4 == mode { sum += l; n += 1 } } }
        let bg = sum / max(n, 1)
        func isInk(_ x: Int, _ y: Int) -> Bool { abs(img.luma(x, y) - bg) > inkThreshold }

        // 每一欄有沒有墨水 → 連續有墨水的欄 = 一個字形
        let inkCols = (x0..<x1).map { x in (y0..<y1).contains { isInk(x, $0) } }
        var glyphs: [Range<Int>] = []
        var start: Int?
        for (i, ink) in inkCols.enumerated() {
            if ink, start == nil { start = x0 + i }
            if !ink, let s = start { glyphs.append(s..<(x0 + i)); start = nil }
        }
        if let s = start { glyphs.append(s..<x1) }

        let bx = Int(box.minX)..<Int(box.maxX)
        let kept = glyphs.filter { g in
            let overlap = max(0, min(g.upperBound, bx.upperBound) - max(g.lowerBound, bx.lowerBound))
            return Double(overlap) / Double(g.count) >= keepOverlap
        }
        guard let left = kept.map(\.lowerBound).min(), let right = kept.map(\.upperBound).max() else { return nil }

        // 上下:只看保留的欄
        let rows = (y0..<y1).filter { y in kept.contains { g in g.contains { isInk($0, y) } } }
        guard let top = rows.first, let bottom = rows.last else { return nil }

        return CGRect(x: left, y: top, width: right - left, height: bottom + 1 - top)
            .insetBy(dx: -padding, dy: -padding)
            .intersection(bounds)
    }
}
