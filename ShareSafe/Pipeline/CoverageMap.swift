import CoreGraphics
import Foundation

/// 【負責人 C】「哪些格子已經過 OCR 驗證」的地圖。
///
/// 核心不變式:輸出畫面的每個像素,必須屬於「已驗證且套用遮蔽框」的格子,或被覆蓋。
/// M1(整幀閘門)用不到它;M2 開始用它處理局部更新與捲動。
struct CoverageMap {
    let cell: Int
    private(set) var cols: Int
    private(set) var rows: Int
    private var verified: [Bool]

    init(size: CGSize, cell: Int = 8) {
        self.cell = cell
        cols = Int((size.width / CGFloat(cell)).rounded(.up))
        rows = Int((size.height / CGFloat(cell)).rounded(.up))
        verified = Array(repeating: false, count: cols * rows)
    }

    mutating func markVerified(_ rect: CGRect) { set(rect, to: true) }
    mutating func invalidate(_ rect: CGRect) { set(rect, to: false) }
    mutating func invalidateAll() { verified = Array(repeating: false, count: cols * rows) }

    /// 捲動:整體垂直平移 dy 像素(正值=內容往下),新露出的那條自動變成未驗證。
    /// TODO(C):dy 不是 cell 整數倍時的處理(目前四捨五入到格子)。
    mutating func shiftVertically(by dy: CGFloat) {
        let d = Int((dy / CGFloat(cell)).rounded())
        guard d != 0 else { return }
        var next = Array(repeating: false, count: cols * rows)
        for r in 0..<rows {
            let src = r - d
            guard src >= 0, src < rows else { continue }
            for c in 0..<cols { next[r * cols + c] = verified[src * cols + c] }
        }
        verified = next
    }

    /// 尚未驗證的區域(逐列合併相鄰格子,像素座標、左上角原點)
    func unverifiedRects() -> [CGRect] {
        var out: [CGRect] = []
        for r in 0..<rows {
            var c = 0
            while c < cols {
                if verified[r * cols + c] { c += 1; continue }
                let start = c
                while c < cols, !verified[r * cols + c] { c += 1 }
                out.append(CGRect(x: start * cell, y: r * cell, width: (c - start) * cell, height: cell))
            }
        }
        return out
    }

    private mutating func set(_ rect: CGRect, to value: Bool) {
        let c0 = max(0, Int(rect.minX) / cell), c1 = min(cols - 1, Int(rect.maxX - 1) / cell)
        let r0 = max(0, Int(rect.minY) / cell), r1 = min(rows - 1, Int(rect.maxY - 1) / cell)
        guard c0 <= c1, r0 <= r1 else { return }
        for r in r0...r1 { for c in c0...c1 { verified[r * cols + c] = value } }
    }
}
