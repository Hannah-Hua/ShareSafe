// Compositor.render 的效能量測(只量合成,不含 OCR)。在專案根目錄執行:
//   swiftc -O ShareSafe/Render/Compositor.swift ShareSafe/Pipeline/MaskRefiner.swift Tools/CompositorBenchmark/main.swift \
//     -o /tmp/compositor_bench && /tmp/compositor_bench

import CoreVideo
import Foundation

struct SeededRandom {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(bound))
    }
}

func makeBuffer(width: Int, height: Int, rng: inout SeededRandom) -> CVPixelBuffer {
    var out: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs, &out)
    let buffer = out!
    CVPixelBufferLockBaseAddress(buffer, [])
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<height {
        for x in 0..<width {
            let v = UInt8(rng.next(256))
            let p = base + y * bytesPerRow + x * 4
            p[0] = v; p[1] = v; p[2] = v; p[3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}

/// 大小像一段電話號碼的遮蔽框,隨機散在畫面上
func makeMasks(_ count: Int, width: Int, height: Int, rng: inout SeededRandom) -> [CGRect] {
    let scale = Double(width) / 1720
    let w = 240 * scale, h = 36 * scale
    return (0..<count).map { _ in
        CGRect(x: Double(rng.next(max(1, width - Int(w)))), y: Double(rng.next(max(1, height - Int(h)))),
               width: w, height: h)
    }
}

func percentile(_ values: [Double], _ p: Double) -> Double {
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, Int((p / 100 * Double(sorted.count - 1)).rounded()))]
}

/// 檢查輸出:每個框的四角與中心都是遮蔽色(solid 全黑、frosted 為周圍背景色(雜訊底約 127 的灰)),框外隨機取樣的點和原圖一樣
func verify(_ image: CGImage, source: CVPixelBuffer, masks: [CGRect], solid: Bool, rng: inout SeededRandom) -> Bool {
    let w = image.width, h = image.height
    var out = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    // CGContext 記憶體第 0 列是畫面最上面一列,跟專案的左上角原點一致
    func gray(_ x: Int, _ y: Int) -> Int { Int(out[(y * w + x) * 4]) }

    for r in masks {
        let xs = [Int(r.minX.rounded(.up)), Int(r.midX), Int(r.maxX) - 1]
        let ys = [Int(r.minY.rounded(.up)), Int(r.midY), Int(r.maxY) - 1]
        // 霧面 = 框外一圈的背景色;雜訊背景沒有主色,會取平均(約 127);框會互相重疊,所以檢查範圍而不是同一個值
        let ok: (Int) -> Bool = solid ? { $0 == 0 } : { (105...150).contains($0) }
        for x in xs { for y in ys where !ok(gray(x, y)) { return false } }
    }
    CVPixelBufferLockBaseAddress(source, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(source)
    var checked = 0
    while checked < 500 {
        let x = rng.next(w), y = rng.next(h)
        if masks.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: x, y: y)) }) { continue }
        if abs(gray(x, y) - Int(base[y * bytesPerRow + x * 4])) > 2 { return false }
        checked += 1
    }
    return true
}

let sizes = [(1710, 984), (1720, 1968), (3420, 1968)]
let maskCounts = [0, 10, 40, 60, 80, 100, 150, 200]
let warmup = 3, runs = 20
var rng = SeededRandom(state: 7)

// solid = 舊版實心黑、不精修;frosted = 預設的霧面 + MaskRefiner(隨機雜訊背景下精修不會縮框)
let solid = Compositor(); solid.maskStyle = .solid; solid.refineMasks = false
for (label, compositor) in [("solid", solid), ("frosted", Compositor())] {
print("\n[\(label)]\n解析度        遮蔽框   中位數     p95      換算 fps")
for (w, h) in sizes {
    let buffer = makeBuffer(width: w, height: h, rng: &rng)
    for count in maskCounts {
        let masks = makeMasks(count, width: w, height: h, rng: &rng)
        guard let first = compositor.render(buffer: buffer, masks: masks, covers: []),
              verify(first, source: buffer, masks: masks, solid: compositor === solid, rng: &rng) else {
            print("輸出錯誤:\(label) \(w)x\(h)、\(count) 個框,遮蔽框不是單一顏色或框外跟原圖不同")
            exit(1)
        }
        for _ in 0..<warmup { _ = compositor.render(buffer: buffer, masks: masks, covers: []) }
        var times: [Double] = []
        for _ in 0..<runs {
            let t0 = CFAbsoluteTimeGetCurrent()
            guard compositor.render(buffer: buffer, masks: masks, covers: []) != nil else {
                print("render 回傳 nil(\(w)x\(h), \(count) 個框)")
                exit(1)
            }
            times.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
        let median = percentile(times, 50), p95 = percentile(times, 95)
        let size = "\(w)x\(h)".padding(toLength: 12, withPad: " ", startingAt: 0)
        print(String(format: "%@  %5d   %6.1f ms  %6.1f ms  %7.0f", size, count, median, p95, 1000 / median))
    }
}
}
print("輸出檢查全部通過(solid 框內全黑、frosted 框內為周圍背景色,框外與原圖相同)")
