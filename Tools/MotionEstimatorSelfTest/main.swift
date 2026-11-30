// MotionEstimator 的合成圖自動測試。在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/MotionEstimator.swift \
//     Tools/MotionEstimatorSelfTest/main.swift -o /tmp/motion_selftest && /tmp/motion_selftest
// 全部通過時結束碼為 0,任何一項失敗為 1。

import CoreVideo
import Foundation

let width = 1720
let height = 1968

/// 固定種子的亂數,每次跑結果都一樣
struct SeededRandom {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(bound))
    }
}

/// 一份比視窗高的「文件」:白底、每 24 列一行字,字是隨機的深色小塊
func makeDocument(seed: UInt64, rows: Int) -> [UInt8] {
    var rng = SeededRandom(state: seed)
    var doc = [UInt8](repeating: 255, count: rows * width)
    for r in 0..<rows where (4..<18).contains(r % 24) {
        var x = 0
        while x < width {
            let ink = rng.next(10) < 3
            for dx in 0..<min(3, width - x) where ink { doc[r * width + x + dx] = 30 }
            x += 3
        }
    }
    return doc
}

func makeBuffer(height h: Int, pixel: (Int, Int) -> UInt8) -> CVPixelBuffer {
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, h, kCVPixelFormatType_32BGRA, nil, &out)
    let buffer = out!
    CVPixelBufferLockBaseAddress(buffer, [])
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<h {
        for x in 0..<width {
            let v = pixel(x, y)
            let p = base + y * bytesPerRow + x * 4
            p[0] = v; p[1] = v; p[2] = v; p[3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}

/// 從文件第 offset 列開始看到的視窗畫面
func view(_ doc: [UInt8], offset: Int) -> CVPixelBuffer {
    makeBuffer(height: height) { x, y in doc[(offset + y) * width + x] }
}

let estimator = MotionEstimator()
let docA = makeDocument(seed: 1, rows: height + 400)
let docB = makeDocument(seed: 2, rows: height + 400)
let start = view(docA, offset: 200)

var failures = 0
func check(_ name: String, _ previous: CVPixelBuffer, _ current: CVPixelBuffer, expect: Int?) {
    let result = estimator.estimate(previous: previous, current: current)
    let got = result.map { "dy=\(Int($0.dy)), residual=\(String(format: "%.4f", $0.residual))" } ?? "nil"
    let want = expect.map { "dy=\($0)" } ?? "nil"
    let ok = result.map { Int($0.dy) } == expect
    if !ok { failures += 1 }
    print("\(ok ? "通過" : "失敗")  \(name):預期 \(want),實際 \(got)")
}

// 內容往下移 37 列 = 視窗看的位置往上 37 列
check("內容往下移 37 列", start, view(docA, offset: 163), expect: 37)
// 使用者往下捲 → 內容往上移 50 列
check("內容往上移 50 列", start, view(docA, offset: 250), expect: -50)
check("沒有移動", start, view(docA, offset: 200), expect: 0)
check("換頁(完全不同的內容)", start, view(docB, offset: 200), expect: nil)

let blank = makeBuffer(height: height) { _, _ in 200 }
check("空白頁", blank, blank, expect: nil)

let stripes: (Int) -> CVPixelBuffer = { shift in
    makeBuffer(height: height) { x, y in ((y + shift) % 40 < 10 && (x / 7) % 3 == 0) ? 30 : 250 }
}
check("重複圖案(每 40 列重複,移 40 列)", stripes(0), stripes(40), expect: nil)

let shorter = makeBuffer(height: height - 68) { x, y in docA[(200 + y) * width + x] }
check("兩張尺寸不同", start, shorter, expect: nil)

let moved = view(docA, offset: 163)
let runs = 5
let t0 = Date()
for _ in 0..<runs { _ = estimator.estimate(previous: start, current: moved) }
let ms = Date().timeIntervalSince(t0) * 1000 / Double(runs)
print(String(format: "\n%dx%d 每次估計平均 %.1f ms(-O 編譯)", width, height, ms))

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)
