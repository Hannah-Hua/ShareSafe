// FrameGate 三狀態與 CoverageMap 的自動測試(合成畫面 + 假 OCR,不需要螢幕錄製權限)。
// 在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/FrameGate.swift ShareSafe/Pipeline/FrameGateDiagnostics.swift \
//     ShareSafe/Pipeline/CoverageMap.swift ShareSafe/Pipeline/MotionEstimator.swift ShareSafe/Metrics/MetricsLogger.swift \
//     Tools/FrameGateSelfTest/main.swift -o /tmp/framegate_selftest && /tmp/framegate_selftest
// 全部通過時結束碼為 0,任何一項失敗為 1。
//
// 目前的 FrameGate:畫面完全沒變 → 不處理;有變動 → 整幀 OCR 後才輸出;狀態(stable/scrolling/frozen)只寫進 metrics。
// 「世界」= 一串行 ID,每行 20 像素高;ID >= 1000 代表敏感行。畫面由 ID 決定性地畫出,
// 假 OCR 從畫面像素讀回 ID,所以測試的是 FrameGate 真的看了像素,不是看世界模型。
// 最重要的檢查是 presenter 裡的不變式:**每一次 present,每一條敏感行的每一列都必須被 mask 或 cover 蓋住**。

import CoreMedia
import CoreVideo
import Foundation

let W = 320, H = 640, LINE = 20
let nLines = H / LINE
let sensitiveFrom = 1000

var failures = 0
func check(_ ok: @autoclosure () -> Bool, _ msg: String, line: Int = #line) {
    if !ok() { failures += 1; print("FAIL(line \(line)): \(msg)") }
}

// MARK: - 合成畫面

func makeBuffer(_ world: [Int], width: Int = W) -> CVPixelBuffer {
    let W = width
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, nil, &pb)
    let buf = pb!
    CVPixelBufferLockBaseAddress(buf, [])
    let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
    let bpr = CVPixelBufferGetBytesPerRow(buf)
    for y in 0..<H {
        let id = world[y / LINE]
        for x in 0..<W {
            let p = base + y * bpr + x * 4
            if x == 0 {
                p[0] = UInt8(id & 255); p[1] = UInt8(id >> 8); p[2] = 0
            } else {
                var s = UInt32(truncatingIfNeeded: id &* 2654435761 &+ x &* 40503 &+ (y % LINE) &* 9973)
                s ^= s >> 13; s &*= 0x5bd1e995; s ^= s >> 15
                p[0] = UInt8(s & 255); p[1] = UInt8((s >> 8) & 255); p[2] = UInt8((s >> 16) & 255)
            }
            p[3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    return buf
}

func lineID(_ buf: CVPixelBuffer, line: Int) -> Int {
    CVPixelBufferLockBaseAddress(buf, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
    let p = base + (line * LINE) * CVPixelBufferGetBytesPerRow(buf)
    return Int(p[0]) | (Int(p[1]) << 8)
}

var seqCounter: UInt64 = 0
func frame(_ world: [Int], width: Int = W) -> CapturedFrame {
    seqCounter += 1
    return CapturedFrame(buffer: makeBuffer(world, width: width), seq: seqCounter, dirtyRects: [],
                         timestamp: CMClockGetTime(CMClockGetHostTimeClock()))
}

// MARK: - 假元件

final class FakeOCR: OCRProviding, @unchecked Sendable {
    var calls: [CGRect?] = []
    var failNext = 0
    /// 每次辨識先睡多久(模擬 OCR 忙碌)
    var delayNs: UInt64 = 0
    /// 整幀(roi 為 nil 或高度超過一半)時漏讀這些行,模擬 Vision 偶爾漏讀
    var missOnFull: Set<Int> = []
    struct Fail: Error {}
    func recognize(_ buffer: CVPixelBuffer, roi: CGRect?) async throws -> [TextLine] {
        calls.append(roi)
        if delayNs > 0 { try? await Task.sleep(nanoseconds: delayNs) }
        if failNext > 0 { failNext -= 1; throw Fail() }
        var out: [TextLine] = []
        for l in 0..<nLines {
            let rect = CGRect(x: 0, y: l * LINE, width: W, height: LINE)
            if let roi, !roi.intersects(rect) { continue }
            let id = lineID(buffer, line: l)
            if missOnFull.contains(l), roi == nil || roi!.height > CGFloat(H) / 2 { continue }
            out.append(TextLine(text: id >= sensitiveFrom ? "SECRET" : "plain", rect: rect) { _ in rect })
        }
        return out
    }
}

struct FakeDetector: Detecting {
    func maskBoxes(for lines: [TextLine]) -> [MaskBox] {
        lines.filter { $0.text == "SECRET" }.map { MaskBox(rect: $0.rect, kind: .keyword) }
    }
}

final class FakePresenter: FramePresenting, @unchecked Sendable {
    struct Call { let masks: [CGRect]; let covers: [CGRect] }
    var calls: [Call] = []
    var invariantViolations = 0
    func present(_ frame: CapturedFrame, masks: [CGRect], covers: [CGRect]) {
        calls.append(Call(masks: masks, covers: covers))
        // 不變式:每條敏感行的每一列都被蓋住
        for l in 0..<nLines where lineID(frame.buffer, line: l) >= sensitiveFrom {
            for y in (l * LINE)..<((l + 1) * LINE) {
                let pt = CGPoint(x: W / 2, y: y)
                let hit = masks.contains { $0.contains(pt) } || covers.contains { $0.contains(pt) }
                if !hit { invariantViolations += 1 }
            }
        }
    }
}

var gateCounter = 0
/// 回傳 (gate, 假 OCR, 假 presenter, metrics CSV 所在資料夾)
func makeGate(motion: MotionEstimating = MotionEstimator(), settle: Bool = false) -> (FrameGate, FakeOCR, FakePresenter) {
    let (g, o, p, _) = makeGateWithDir(motion: motion, settle: settle)
    return (g, o, p)
}

func makeGateWithDir(motion: MotionEstimating = MotionEstimator(), settle: Bool = false) -> (FrameGate, FakeOCR, FakePresenter, URL) {
    gateCounter += 1
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sharesafe-gate-selftest-\(getpid())-\(gateCounter)")
    let ocr = FakeOCR(), pres = FakePresenter()
    var c = FrameGateConfig()
    c.settleEnabled = settle; c.settleDelay = 0.02; c.settleStripHeight = 240; c.settleOverlap = 60
    let gate = FrameGate(ocr: ocr, detector: FakeDetector(), presenter: pres,
                         metrics: MetricsLogger(directory: dir), motion: motion, config: c)
    return (gate, ocr, pres, dir)
}

/// 讀 metrics CSV,回傳每一列的 state 欄(第 3 欄)
func loggedStates(_ dir: URL) -> [String] {
    guard let name = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.first(where: { $0.hasSuffix(".csv") }),
          let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) else { return [] }
    return text.split(separator: "\n").dropFirst().map { String($0.split(separator: ",", omittingEmptySubsequences: false)[2]) }
}

func fullHeight(_ r: CGRect?) -> Bool { r == nil || (r!.height >= CGFloat(H) - 1) }

func baseWorld() -> [Int] { (0..<nLines).map { $0 % 5 == 2 ? sensitiveFrom + $0 : 100 + $0 } }

// MARK: - CoverageMap

do {
    var m = CoverageMap(size: CGSize(width: 64, height: 64), cell: 8)
    m.markVerified(CGRect(x: 0, y: 0, width: 64, height: 64))
    m.shiftVertically(by: 8)                                  // 整數倍:只有頂端一格變未驗證
    check(m.unverifiedBands() == [CGRect(x: 0, y: 0, width: 64, height: 8)], "整數倍位移:\(m.unverifiedBands())")

    m = CoverageMap(size: CGSize(width: 64, height: 64), cell: 8)
    m.markVerified(CGRect(x: 0, y: 0, width: 64, height: 64))
    m.shiftVertically(by: 3)                                  // 非整數倍:新露出的 3 列使頂端格子未驗證
    check(m.unverifiedBands() == [CGRect(x: 0, y: 0, width: 64, height: 8)], "dy=3:\(m.unverifiedBands())")

    m = CoverageMap(size: CGSize(width: 64, height: 64), cell: 8)
    m.markVerified(CGRect(x: 0, y: 16, width: 64, height: 8))  // 只有第 2 列格子已驗證
    m.shiftVertically(by: 4)                                  // 位移後橫跨 2 個來源格,只有一個已驗證 → 不能算已驗證
    check(m.unverifiedBands() == [CGRect(x: 0, y: 0, width: 64, height: 64)], "dy=4 單格不可保留:\(m.unverifiedBands())")

    m = CoverageMap(size: CGSize(width: 64, height: 64), cell: 8)
    m.markVerified(CGRect(x: 0, y: 0, width: 64, height: 64))
    m.shiftVertically(by: -5)                                 // 負 dy:底端未驗證
    check(m.unverifiedBands() == [CGRect(x: 0, y: 56, width: 64, height: 8)], "dy=-5:\(m.unverifiedBands())")

    m = CoverageMap(size: CGSize(width: 64, height: 64), cell: 8)
    m.markVerified(CGRect(x: 0, y: 0, width: 64, height: 64))
    m.shiftVertically(by: 100)                                // 位移超過整個畫面
    check(m.unverifiedBands() == [CGRect(x: 0, y: 0, width: 64, height: 64)], "dy 超出畫面")
}

// 連續位移 100 次(分工表的驗收項目):誤差不能累積。
// 做法:用「逐像素」的真值陣列同步位移,每一步都檢查「CoverageMap 說已驗證的格子,真值裡每個像素都真的已驗證」
// (安全性:不能把沒驗證過的內容誤判成已驗證)。每 10 次位移後對最上方新露出的一條重新驗證,模擬 FrameGate 補 OCR。
do {
    let n = 64, cell = 8
    var m = CoverageMap(size: CGSize(width: n, height: n), cell: cell)
    var truth = Array(repeating: true, count: n)          // 每一列像素是否真的已驗證(橫向一致,只看垂直)
    m.markVerified(CGRect(x: 0, y: 0, width: n, height: n))
    var seed: UInt64 = 12345
    func rnd(_ k: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(k)) }
    var unsafeStep: Int? = nil
    for step in 1...100 {
        var dy = rnd(15) - 7                               // -7...7,多半不是 8 的倍數
        if dy == 0 { dy = 3 }
        m.shiftVertically(by: CGFloat(dy))
        var next = Array(repeating: false, count: n)
        for y in 0..<n { let s = y - dy; if s >= 0, s < n { next[y] = truth[s] } }
        truth = next
        if step % 10 == 0 {                                // 補驗證最上面一格(整格,對齊 cell)
            m.markVerified(CGRect(x: 0, y: 0, width: n, height: cell))
            for y in 0..<cell { truth[y] = true }
        }
        let bad = Set(m.unverifiedRects().map { Int($0.minY) / cell })
        for r in 0..<(n / cell) where !bad.contains(r) {
            if (r * cell..<(r + 1) * cell).contains(where: { !truth[$0] }) && unsafeStep == nil { unsafeStep = step }
        }
    }
    check(unsafeStep == nil, "連續位移 100 次後,CoverageMap 把沒驗證過的像素當成已驗證(第 \(unsafeStep ?? 0) 次)")
}

// MARK: - FrameGate

// 1) 第一幀 → frozen、整幀 OCR、揭開
do {
    let (gate, ocr, pres) = makeGate()
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(ocr.calls.count == 1 && fullHeight(ocr.calls[0]), "第一幀應整幀 OCR:\(ocr.calls)")
    check(pres.calls.count == 1 && pres.calls[0].covers.isEmpty, "第一幀驗證完才輸出")
    check(pres.calls[0].masks.count == world.filter { $0 >= sensitiveFrom }.count, "遮蔽框數量")

    // 2) 完全相同的幀 → 不 OCR、不重畫
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(ocr.calls.count == 1 && pres.calls.count == 1, "沒變的幀不該處理")

    // 3) 一行內容改變(新增敏感字)→ 整幀 OCR,驗證完才輸出一次
    world[7] = sensitiveFrom + 77
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(ocr.calls.count == 2 && fullHeight(ocr.calls[1]), "有變動一律整幀 OCR:\(ocr.calls)")
    check(pres.calls.count == 2, "驗證完只輸出一次(總共 2):\(pres.calls.count)")
    check(pres.calls[1].covers.isEmpty, "輸出時不該有 cover")
    check(pres.calls[1].masks.contains { $0.contains(CGPoint(x: 10, y: 7 * LINE + 5)) }, "新敏感行要有遮蔽框")

    // 4) 整頁往下捲 3 行 → 整幀 OCR,新露出的敏感行與位移後的舊敏感行都要有遮蔽框
    let k = 3
    world = Array(([0, 0, 0] + world).prefix(nLines))
    world[0] = 300; world[1] = 301; world[2] = sensitiveFrom + 300   // 新露出的三行(最後一行敏感)
    let before = ocr.calls.count, presBefore = pres.calls.count
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(ocr.calls.count == before + 1 && fullHeight(ocr.calls.last!), "捲動後應整幀 OCR:\(ocr.calls.suffix(1))")
    check(pres.calls.count - presBefore == 1, "捲動:驗證完只輸出一次")
    check(pres.calls.last!.covers.isEmpty, "捲動驗證完不該有 cover")
    check(pres.calls.last!.masks.contains { $0.contains(CGPoint(x: 10, y: 2 * LINE + 5)) }, "新露出的敏感行要有遮蔽框")
    let expectedMasks = world.filter { $0 >= sensitiveFrom }.count
    check(pres.calls.last!.masks.count == expectedMasks, "捲動後遮蔽框數 \(pres.calls.last!.masks.count) 應等於敏感行數 \(expectedMasks)")
    _ = k

    // 5) 換成完全不同的一頁 → frozen:整幀 OCR
    let page2 = (0..<nLines).map { $0 % 4 == 1 ? sensitiveFrom + 500 + $0 : 700 + $0 }
    await gate.submit(frame(page2)); await gate.waitUntilIdle()
    check(fullHeight(ocr.calls.last!), "換頁應整幀 OCR:\(ocr.calls.suffix(1))")
    check(pres.calls.last!.covers.isEmpty, "換頁驗證完才輸出")
    check(pres.invariantViolations == 0, "流程 1–5:有 \(pres.invariantViolations) 列敏感行未被蓋住")
}

// 6) fail-closed:局部 OCR 失敗 → 不輸出(維持上一張已驗證畫面);下一幀重試成功才輸出
do {
    let (gate, ocr, pres) = makeGate()
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    world[4] = sensitiveFrom + 44
    ocr.failNext = 1
    let before = pres.calls.count
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(pres.calls.count == before, "OCR 失敗時不可輸出新畫面")
    // 畫面沒有再變,但上一次沒驗證成功 → 下一幀(內容相同)必須重試
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(pres.calls.count == before + 1 && pres.calls.last!.covers.isEmpty, "重試成功後才輸出")
    check(pres.calls.last!.masks.contains { $0.contains(CGPoint(x: 10, y: 4 * LINE + 5)) }, "重試後新敏感行要有遮蔽框")
    check(pres.invariantViolations == 0, "OCR 失敗流程:有 \(pres.invariantViolations) 列未被蓋住")
}

// 7) fail-closed:第一幀 OCR 失敗 → 完全不輸出
do {
    let (gate, ocr, pres) = makeGate()
    ocr.failNext = 1
    await gate.submit(frame(baseWorld())); await gate.waitUntilIdle()
    check(pres.calls.isEmpty, "第一幀 OCR 失敗不可輸出")
}

// 8) 位移估計失敗(模擬)→ frozen 整幀 OCR
struct NoMotion: MotionEstimating {
    func estimate(previous: CVPixelBuffer, current: CVPixelBuffer) -> MotionEstimate? { nil }
}
do {
    let (gate, ocr, pres) = makeGate(motion: NoMotion())
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    world = Array(world.dropLast(3)); world.insert(contentsOf: [301, 302, sensitiveFrom + 303], at: 0)
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(fullHeight(ocr.calls.last!), "估計失敗應整幀 OCR")
    check(pres.invariantViolations == 0, "估計失敗流程:有 \(pres.invariantViolations) 列未被蓋住")
}

// 8b) 容忍 1~2 級的整體雜訊(實測終端機捲動後的樣子),但文字變化(差很多)一定要被抓到
do {
    func noisy(_ buf: CVPixelBuffer, amount: Int, onlyRows: Range<Int>? = nil) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, nil, &pb)
        let d = pb!
        CVPixelBufferLockBaseAddress(buf, .readOnly); CVPixelBufferLockBaseAddress(d, [])
        let sp = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
        let dp = CVPixelBufferGetBaseAddress(d)!.assumingMemoryBound(to: UInt8.self)
        let sb = CVPixelBufferGetBytesPerRow(buf), db = CVPixelBufferGetBytesPerRow(d)
        for y in 0..<H { for x in 0..<(W * 4) {
            let v = Int(sp[y * sb + x])
            let within = onlyRows?.contains(y) ?? true
            let add = (within && x % 4 != 3) ? amount : 0
            dp[y * db + x] = UInt8(max(0, min(255, v + add)))
        } }
        CVPixelBufferUnlockBaseAddress(d, []); CVPixelBufferUnlockBaseAddress(buf, .readOnly)
        return d
    }
    let world = baseWorld()
    let base = makeBuffer(world)
    check(FrameDiff.changedRows(old: base, new: noisy(base, amount: 2), dy: 0, tolerance: 2).isEmpty, "差 2 級的整體雜訊應視為沒變")
    check(!FrameDiff.changedRows(old: base, new: noisy(base, amount: 2), dy: 0, tolerance: 0).isEmpty, "tolerance=0 時差 2 級要算不同")
    let changed = FrameDiff.changedRows(old: base, new: noisy(base, amount: 40, onlyRows: 100..<120), dy: 0, tolerance: 2)
    check(changed == Array(100..<120), "差 40 級的列一定要被抓到:\(changed.count) 列")
    // 整幀:雜訊幀不該觸發任何 OCR
    let (gate, ocr, pres) = makeGate()
    await gate.submit(CapturedFrame(buffer: base, seq: 900, dirtyRects: [], timestamp: CMClockGetTime(CMClockGetHostTimeClock())))
    await gate.waitUntilIdle()
    let before = ocr.calls.count
    await gate.submit(CapturedFrame(buffer: noisy(base, amount: 2), seq: 901, dirtyRects: [], timestamp: CMClockGetTime(CMClockGetHostTimeClock())))
    await gate.waitUntilIdle()
    check(ocr.calls.count == before && pres.calls.count == 1, "只有雜訊的幀不該重新 OCR 或重畫")
}

// 8c) 狀態分類(只寫進 metrics):少數列變 → stable;整頁平移 → scrolling;整頁換掉 → frozen
do {
    let (gate, _, _, dir) = makeGateWithDir()
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    world[7] = sensitiveFrom + 77
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    world = Array(([300, 301, sensitiveFrom + 300] + world).prefix(nLines))
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    let page2 = (0..<nLines).map { $0 % 4 == 1 ? sensitiveFrom + 500 + $0 : 700 + $0 }
    await gate.submit(frame(page2)); await gate.waitUntilIdle()
    let states = loggedStates(dir)
    check(states == ["frozen", "stable", "scrolling", "frozen"], "狀態分類:\(states)")
}

// 9) 複查:整幀 OCR 漏讀一條敏感行 → 畫面停下後,分條複查把它補上(只加不減)
do {
    let (gate, ocr, pres) = makeGate(settle: true)
    let world = baseWorld()
    let missed = world.firstIndex { $0 >= sensitiveFrom }!
    ocr.missOnFull = [missed]
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    let last = pres.calls.last!
    check(last.masks.contains { $0.contains(CGPoint(x: 10, y: missed * LINE + 5)) }, "複查應補上整幀漏讀的敏感行(line \(missed))")
    check(pres.calls.count >= 2, "複查有新增遮蔽框時應再輸出一次:\(pres.calls.count)")
    let expected = world.filter { $0 >= sensitiveFrom }.count
    check(last.masks.count == expected, "複查後遮蔽框數 \(last.masks.count) 應等於敏感行數 \(expected)(不重複)")
}

// 10) 複查期間來了新幀 → 放棄複查、先處理新幀,不阻塞
do {
    let (gate, ocr, pres) = makeGate(settle: true)
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    world[3] = sensitiveFrom + 3
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(pres.calls.last!.masks.contains { $0.contains(CGPoint(x: 10, y: 3 * LINE + 5)) }, "新幀的敏感行要有遮蔽框")
    check(pres.invariantViolations == 0, "複查流程:有 \(pres.invariantViolations) 列未被蓋住")
    _ = ocr
}

// 11) 視窗縮放(尺寸改變):不沿用舊遮蔽框,即使內容一樣也要重新整幀 OCR 後才輸出
do {
    let (gate, ocr, pres, dir) = makeGateWithDir()
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    let ocrBefore = ocr.calls.count, presBefore = pres.calls.count
    world[9] = sensitiveFrom + 99
    await gate.submit(frame(world, width: 256)); await gate.waitUntilIdle()
    check(ocr.calls.count == ocrBefore + 1 && fullHeight(ocr.calls.last!), "尺寸改變應整幀 OCR:\(ocr.calls.suffix(1))")
    check(pres.calls.count == presBefore + 1 && pres.calls.last!.covers.isEmpty, "尺寸改變:驗證完才輸出一次")
    check(pres.calls.last!.masks.count == world.filter { $0 >= sensitiveFrom }.count, "尺寸改變後遮蔽框要重算")
    // 縮回原尺寸 → 同樣重新驗證
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    check(ocr.calls.count == ocrBefore + 2 && pres.calls.count == presBefore + 2, "縮放回原尺寸也要重新驗證")
    // 尺寸改變但 OCR 失敗 → 不輸出(維持上一張已驗證畫面)
    ocr.failNext = 1
    let p = pres.calls.count
    await gate.submit(frame(world, width: 200)); await gate.waitUntilIdle()
    check(pres.calls.count == p, "尺寸改變且 OCR 失敗:不可輸出")
    check(pres.invariantViolations == 0, "縮放流程:有 \(pres.invariantViolations) 列未被蓋住")
    check(loggedStates(dir).filter { $0 == "frozen" }.count >= 3, "尺寸改變應記為 frozen:\(loggedStates(dir))")
}

// 12) 快速連續變動(模擬快速捲動):OCR 忙碌時湧入大量幀,只處理最新一張;每次輸出都蓋住所有敏感行,最後輸出對應最新畫面
do {
    let (gate, ocr, pres) = makeGate()
    ocr.delayNs = 40_000_000
    var world = baseWorld()
    await gate.submit(frame(world)); await gate.waitUntilIdle()
    let ocrBefore = ocr.calls.count
    for i in 0..<20 {
        world = Array(([2000 + i, 3000 + i] + world).prefix(nLines))    // 每幀往下捲 2 行,新露出的一行是敏感行
        await gate.submit(frame(world))
    }
    await gate.waitUntilIdle()
    let n = ocr.calls.count - ocrBefore
    check(n >= 1 && n <= 4, "20 幀湧入只該處理最新的(實際 OCR \(n) 次)")
    check(pres.calls.last!.masks.count == world.filter { $0 >= sensitiveFrom }.count, "最後輸出要對應最新畫面的遮蔽框")
    check(pres.invariantViolations == 0, "快速捲動流程:有 \(pres.invariantViolations) 列敏感行未被蓋住")
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
