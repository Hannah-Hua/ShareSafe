import CoreGraphics
import CoreVideo
import Foundation

/// 【負責人 A(拆分後)】估計兩幀之間的垂直捲動位移。
///
/// 作法:每一列橫切成 `bins` 段算平均亮度(列輪廓),逐一試每個 dy 找輪廓差異最小者,
/// 再逐像素做殘差檢查。任何不確定(空白頁、重複圖案、換頁)都回傳 nil → FrameGate 凍結。
/// 已知限制:固定表頭 / 側欄不會跟著捲,會讓殘差變大而回傳 nil(安全但較慢)。
/// 驗證:Tools/MotionEstimatorSelfTest(合成圖,含正負號)。
struct MotionEstimator: MotionEstimating {
    var bins = 32
    /// 搜尋 dy 時每幾列抽一列比對
    var rowStep = 4
    /// 算輪廓與殘差時每幾個像素抽一個
    var pixelStep = 2
    /// 最多搜尋到畫面高度的幾成
    var maxShiftFraction = 0.5
    /// 輪廓標準差(0~255 亮度)低於此值視為空白、無法估計
    var minTexture: Float = 1.0
    /// 與最佳 dy 相距超過幾列的候選,若差異值也接近最佳,視為模稜兩可
    var ambiguityGap = 8
    var ambiguityRatio: Float = 1.5
    var ambiguityFloor: Float = 0.5
    /// 殘差(0~1)超過此值就不採信
    var maxResidual = 0.03

    func estimate(previous: CVPixelBuffer, current: CVPixelBuffer) -> MotionEstimate? {
        let w = CVPixelBufferGetWidth(current), h = CVPixelBufferGetHeight(current)
        guard w == CVPixelBufferGetWidth(previous), h == CVPixelBufferGetHeight(previous),
              w >= bins, h >= 4 * rowStep,
              CVPixelBufferGetPixelFormatType(current) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(previous) == kCVPixelFormatType_32BGRA
        else { return nil }

        CVPixelBufferLockBaseAddress(previous, .readOnly)
        CVPixelBufferLockBaseAddress(current, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(previous, .readOnly)
            CVPixelBufferUnlockBaseAddress(current, .readOnly)
        }
        guard let pBase = CVPixelBufferGetBaseAddress(previous),
              let cBase = CVPixelBufferGetBaseAddress(current) else { return nil }
        let prev = Image(base: UnsafeRawPointer(pBase), bytesPerRow: CVPixelBufferGetBytesPerRow(previous))
        let cur = Image(base: UnsafeRawPointer(cBase), bytesPerRow: CVPixelBufferGetBytesPerRow(current))

        let prevProfile = rowProfiles(prev, width: w, height: h)
        let curProfile = rowProfiles(cur, width: w, height: h)
        guard standardDeviation(curProfile) >= minTexture else { return nil }

        let maxShift = Int(Double(h) * maxShiftFraction)
        var costs = [Float](repeating: .infinity, count: 2 * maxShift + 1)
        prevProfile.withUnsafeBufferPointer { p in
            curProfile.withUnsafeBufferPointer { c in
                for dy in -maxShift...maxShift {
                    // 內容往下移 dy:這一幀第 y 列 = 上一幀第 y - dy 列
                    var sum: Float = 0
                    var n = 0
                    var y = max(0, dy)
                    let end = min(h, h + dy)
                    while y < end {
                        let a = y * bins, b = (y - dy) * bins
                        for k in 0..<bins { sum += abs(c[a + k] - p[b + k]) }
                        n += bins
                        y += rowStep
                    }
                    if n > 0 { costs[dy + maxShift] = sum / Float(n) }
                }
            }
        }

        guard let bestIndex = costs.indices.min(by: { costs[$0] < costs[$1] }) else { return nil }
        let best = costs[bestIndex]
        let rival = costs.indices
            .filter { abs($0 - bestIndex) > ambiguityGap }
            .map { costs[$0] }
            .min() ?? .infinity
        guard rival > best * ambiguityRatio + ambiguityFloor else { return nil }

        let dy = bestIndex - maxShift
        let r = residual(prev, cur, width: w, height: h, dy: dy)
        guard r <= maxResidual else { return nil }
        return MotionEstimate(dy: CGFloat(dy), residual: r)
    }

    // MARK: - 內部

    private struct Image {
        let base: UnsafeRawPointer
        let bytesPerRow: Int

        /// BGRA → 0~255 亮度
        @inline(__always) func luma(x: Int, y: Int) -> Int {
            let p = base.advanced(by: y * bytesPerRow + x * 4).assumingMemoryBound(to: UInt8.self)
            return (Int(p[2]) * 77 + Int(p[1]) * 150 + Int(p[0]) * 29) >> 8
        }
    }

    /// 每列 `bins` 個數字(該段平均亮度),依列串接
    private func rowProfiles(_ img: Image, width: Int, height: Int) -> [Float] {
        let edges = (0...bins).map { $0 * width / bins }
        var out = [Float](repeating: 0, count: height * bins)
        out.withUnsafeMutableBufferPointer { o in
            for y in 0..<height {
                for k in 0..<bins {
                    var sum = 0, n = 0
                    var x = edges[k]
                    while x < edges[k + 1] {
                        sum += img.luma(x: x, y: y)
                        n += 1
                        x += pixelStep
                    }
                    o[y * bins + k] = n > 0 ? Float(sum) / Float(n) : 0
                }
            }
        }
        return out
    }

    /// 上一幀位移 dy 後與這一幀重疊區的平均亮度差(0~1)
    private func residual(_ prev: Image, _ cur: Image, width: Int, height: Int, dy: Int) -> Double {
        var sum = 0, n = 0
        var y = max(0, dy)
        let end = min(height, height + dy)
        while y < end {
            var x = 0
            while x < width {
                sum += abs(cur.luma(x: x, y: y) - prev.luma(x: x, y: y - dy))
                n += 1
                x += pixelStep
            }
            y += pixelStep
        }
        return n == 0 ? 1 : Double(sum) / Double(n) / 255
    }

    private func standardDeviation(_ v: [Float]) -> Float {
        guard !v.isEmpty else { return 0 }
        let mean = v.reduce(0, +) / Float(v.count)
        let variance = v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(v.count)
        return variance.squareRoot()
    }
}
