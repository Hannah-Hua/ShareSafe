import CoreFoundation
import CoreGraphics
import CoreVideo
import Foundation

/// 【負責人 C】fail-closed 閘門:決定「哪些像素可以送出」。
///
/// 核心不變式:輸出視窗上的每一個像素,都屬於「已經過整幀 OCR 驗證、並套用遮蔽框」的那一張畫面。
/// 驗證沒完成(或失敗)之前,輸出視窗維持上一張已驗證的畫面;第一張驗證完成前是全黑。
///
/// 目前的做法(M2 簡化版,與分工表的設計有出入,見下):
///   1. 每次只處理最新一幀;OCR 進行中新來的幀只保留最新一張。
///   2. ScreenCaptureKit 的 dirtyRects 在單一視窗擷取時一律回整張畫面,不能用,
///      所以自己逐列比對前後幀(容許 `rowTolerance` 個亮度等級的雜訊):完全沒變 → 不處理、不重畫。
///   3. 有變動 → **整幀 OCR**,完成後才輸出。OCR 失敗 → 不輸出,下一幀再試。
///   4. 狀態(.stable / .scrolling / .frozen)只用來分類「這次是什麼樣的變動」並寫進 metrics,
///      不影響怎麼驗證:一律整幀 OCR。
///   5. 畫面停下來之後,用分條 OCR 再看一次(`settle`),只會「新增」遮蔽框,補整幀漏讀的行。
///
/// 與分工表的出入:分工表設計 .stable 沿用遮蔽框、.scrolling 平移遮蔽框並只對新露出的條 OCR(局部 OCR + covers)、
/// .frozen 整幀 OCR。實測局部 OCR 不可靠(同一行 Email 整幀讀 "mliu45@example.net",局部 ROI 會讀成
/// "mliu45Cexample.net" 或亂碼,造成漏遮),Excel 的平滑捲動是子像素位移、逐列比對也對不上,
/// 而整幀 OCR 本來就只要約 0.5–0.6 秒,所以目前不做局部更新。詳見 TestMatrix.md。
/// `CoverageMap` 與 `MotionEstimator` 保留給之後的局部更新(尚未接入驗證流程;位移估計只用於狀態分類)。
enum GateState: String, Sendable {
    /// 只有少數列變動(例如游標、一兩行新內容)
    case stable
    /// 內容整體平移(MotionEstimator 估得出位移,且位移後大部分列對得上)
    case scrolling
    /// 第一幀、尺寸改變、位移估不出來、差異太大(換頁)
    case frozen
}

/// 狀態判斷與複查的參數(測試用,正式執行用預設值)
struct FrameGateConfig: Sendable {
    /// 原位比對不同的列占比 ≤ 此值 → .stable
    var stableMaxChangedFraction = 0.30
    /// 位移後仍不同的列占比 ≤ 此值 → .scrolling,否則 .frozen
    var scrollMaxChangedFraction = 0.50
    /// 逐列比對時,每個色彩通道容許的最大差異(0~255)。實測終端機視窗捲動後,約 75% 的列和位移後的上一幀只差 1~2,
    /// 其餘有變動的列差 30 以上,中間幾乎沒有,所以 2 是安全的:任何看得見的文字變化都遠大於它。
    var rowTolerance = 2
    /// 畫面停下來(沒有新幀)多久後,做一次「換個切法」的複查;Vision 對同一張圖整幀 OCR 每次結果一樣,
    /// 所以複查改用分條 OCR,條與條之間有重疊,能補到整幀漏讀的行。
    var settleEnabled = true
    var settleDelay: TimeInterval = 1.0
    var settleStripHeight: CGFloat = 700
    var settleOverlap: CGFloat = 120
    /// 診斷輸出的上限(只在設了環境變數 SHARESAFE_DUMP_DIR 時有用,見 FrameGateDiagnostics)
    var dumpLimit = 12
}

actor FrameGate {
    private let ocr: OCRProviding
    private let detector: Detecting
    private let presenter: FramePresenting
    private let metrics: MetricsLogger
    private let motion: MotionEstimating
    private let config: FrameGateConfig
    private let diagnostics: FrameGateDiagnostics

    private var latest: CapturedFrame?
    private var busy = false

    /// 最近一次「已送出」的幀與它的遮蔽框(之後的幀都跟它比)
    private var shown: CapturedFrame?
    private var shownMasks: [CGRect] = []
    /// 目前畫面的遮蔽框來自一次整幀 OCR,還沒做過複查
    private var needsSettle = false

    init(ocr: OCRProviding, detector: Detecting, presenter: FramePresenting, metrics: MetricsLogger,
         motion: MotionEstimating = MotionEstimator(), config: FrameGateConfig = FrameGateConfig()) {
        self.ocr = ocr
        self.detector = detector
        self.presenter = presenter
        self.metrics = metrics
        self.motion = motion
        self.config = config
        self.diagnostics = FrameGateDiagnostics(limit: config.dumpLimit)
    }

    /// 由 CaptureService 的 onFrame 呼叫
    func submit(_ frame: CapturedFrame) {
        latest = frame
        guard !busy else { return }
        busy = true
        Task { await self.drain() }
    }

    /// 等目前所有幀處理完(測試用)
    func waitUntilIdle() async {
        while busy { await Task.yield() }
    }

    private func drain() async {
        while true {
            if let frame = latest {
                latest = nil
                await process(frame)
                continue
            }
            guard config.settleEnabled, needsSettle else { break }
            try? await Task.sleep(nanoseconds: UInt64(config.settleDelay * 1_000_000_000))
            if latest != nil { continue }       // 等待期間來了新幀:先處理新幀
            await settle()
        }
        busy = false
    }

    // MARK: - 每幀流程

    private func process(_ frame: CapturedFrame) async {
        let t0 = CFAbsoluteTimeGetCurrent()
        let size = frame.size
        let h = Int(size.height)

        guard let prev = shown, prev.size == size, FrameDiff.isComparable(prev.buffer, frame.buffer) else {
            await verify(frame, t0: t0, state: .frozen, note: shown == nil ? "first frame" : "size/format changed")
            return
        }

        // 1) 原位比對:完全沒變 → 畫面維持原樣,不處理
        let inPlace = FrameDiff.changedRows(old: prev.buffer, new: frame.buffer, dy: 0, tolerance: config.rowTolerance)
        if inPlace.isEmpty { return }

        // 2) 分類這次是什麼樣的變動(只用於 metrics,不改變驗證方式)
        if Double(inPlace.count) / Double(h) <= config.stableMaxChangedFraction {
            await verify(frame, t0: t0, state: .stable, note: "changed=\(inPlace.count * 100 / max(1, h))%")
            return
        }
        guard let est = motion.estimate(previous: prev.buffer, current: frame.buffer), Int(est.dy.rounded()) != 0 else {
            diagnostics.dumpPair(prev, frame, tag: "noest")
            await verify(frame, t0: t0, state: .frozen, note: "no motion estimate (inplace=\(inPlace.count * 100 / max(1, h))%)")
            return
        }
        let dy = Int(est.dy.rounded())
        let changed = FrameDiff.changedRows(old: prev.buffer, new: frame.buffer, dy: dy, tolerance: config.rowTolerance)
        if Double(changed.count) / Double(h) <= config.scrollMaxChangedFraction {
            await verify(frame, t0: t0, state: .scrolling, note: "dy=\(dy) changed=\(changed.count * 100 / max(1, h))%")
        } else {
            diagnostics.dumpPair(prev, frame, tag: "resid")
            await verify(frame, t0: t0, state: .frozen, note: "scroll residual too large dy=\(dy) changed=\(changed.count * 100 / max(1, h))%")
        }
    }

    /// 整幀 OCR,完成後才輸出;失敗就不輸出、狀態不動(輸出視窗維持上一張已驗證畫面,第一張之前是全黑)
    private func verify(_ frame: CapturedFrame, t0: Double, state: GateState, note: String) async {
        let size = frame.size
        do {
            let lines = try await ocr.recognize(frame.buffer, roi: nil)
            let t1 = CFAbsoluteTimeGetCurrent()
            let boxes = detector.maskBoxes(for: lines).map(\.rect)
            diagnostics.dumpVerify(frame, lines: lines, masks: boxes, note: note)
            diagnostics.dumpSuspects(frame, lines: lines, masks: boxes)
            presenter.present(frame, masks: boxes, covers: [])
            shown = frame
            shownMasks = boxes
            needsSettle = true
            log(frame, state.rawValue, t0, ocrMs: (t1 - t0) * 1000, masks: boxes.count, note: note)
        } catch {
            metrics.log(seq: frame.seq, state: state.rawValue,
                        width: Int(size.width), height: Int(size.height),
                        ocrMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000, totalMs: 0,
                        captureTime: frame.timestamp, masks: 0, note: "OCR error: \(error.localizedDescription)")
        }
    }

    // MARK: - 複查

    /// 畫面停下來後,用「分條、有重疊」的 OCR 再看一次目前這張,把整幀 OCR 漏讀的行補上。
    /// 只會「加」遮蔽框,不會拿掉;途中有新幀就放棄,留到下次再做。
    private func settle() async {
        guard let frame = shown else { needsSettle = false; return }
        needsSettle = false
        let size = frame.size
        let step = max(1, config.settleStripHeight - config.settleOverlap)
        var strips: [CGRect] = []
        var y: CGFloat = 0
        while y < size.height {
            strips.append(CGRect(x: 0, y: y, width: size.width, height: min(config.settleStripHeight, size.height - y)))
            if y + config.settleStripHeight >= size.height { break }
            y += step
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        var lines: [TextLine] = []
        do {
            for roi in strips {
                if latest != nil { needsSettle = true; return }
                lines += try await ocr.recognize(frame.buffer, roi: roi)
            }
        } catch { return }
        if latest != nil { needsSettle = true; return }
        var merged = shownMasks
        for r in detector.maskBoxes(for: lines).map(\.rect) where !Self.isCovered(r, by: merged) { merged.append(r) }
        guard merged.count > shownMasks.count else { return }
        let added = merged.count - shownMasks.count
        presenter.present(frame, masks: merged, covers: [])
        shownMasks = merged
        log(frame, "settle", t0, ocrMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000, masks: merged.count, note: "settle +\(added)")
    }

    /// r 有六成以上的面積落在某個既有遮蔽框內,就算已經遮到
    static func isCovered(_ r: CGRect, by masks: [CGRect]) -> Bool {
        let area = r.width * r.height
        return masks.contains { let i = $0.intersection(r); return !i.isNull && i.width * i.height >= 0.6 * area }
    }

    private func log(_ frame: CapturedFrame, _ state: String, _ t0: Double, ocrMs: Double, masks: Int, note: String) {
        metrics.log(seq: frame.seq, state: state,
                    width: Int(frame.size.width), height: Int(frame.size.height),
                    ocrMs: ocrMs, totalMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000,
                    captureTime: frame.timestamp, masks: masks, note: note)
    }
}

// MARK: - 前後幀比對

enum FrameDiff {
    static func isComparable(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        CVPixelBufferGetWidth(a) == CVPixelBufferGetWidth(b)
            && CVPixelBufferGetHeight(a) == CVPixelBufferGetHeight(b)
            && CVPixelBufferGetPixelFormatType(a) == kCVPixelFormatType_32BGRA
            && CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA
    }

    /// 新幀中「內容與舊幀不同」的列。內容往下移 dy:新幀第 y 列應等於舊幀第 y - dy 列;
    /// 舊幀沒有對應列(新露出的)一律算不同。先 memcmp,位元組相同就是相同;
    /// 不同時再逐位元組看,任一色彩通道差超過 tolerance 才算不同(alpha 不看)。
    static func changedRows(old: CVPixelBuffer, new: CVPixelBuffer, dy: Int, tolerance: Int = 0) -> [Int] {
        let w = CVPixelBufferGetWidth(new), h = CVPixelBufferGetHeight(new)
        CVPixelBufferLockBaseAddress(old, .readOnly)
        CVPixelBufferLockBaseAddress(new, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(old, .readOnly)
            CVPixelBufferUnlockBaseAddress(new, .readOnly)
        }
        guard let ob = CVPixelBufferGetBaseAddress(old), let nb = CVPixelBufferGetBaseAddress(new) else {
            return Array(0..<h)
        }
        let os = CVPixelBufferGetBytesPerRow(old), ns = CVPixelBufferGetBytesPerRow(new)
        var rows: [Int] = []
        for y in 0..<h {
            let src = y - dy
            if src < 0 || src >= h { rows.append(y); continue }
            let a = nb + y * ns, b = ob + src * os
            if memcmp(a, b, w * 4) == 0 { continue }
            if tolerance > 0 && rowWithinTolerance(a, b, count: w, tolerance: tolerance) { continue }
            rows.append(y)
        }
        return rows
    }

    private static func rowWithinTolerance(_ a: UnsafeRawPointer, _ b: UnsafeRawPointer, count: Int, tolerance: Int) -> Bool {
        let p = a.assumingMemoryBound(to: UInt8.self), q = b.assumingMemoryBound(to: UInt8.self)
        let t = tolerance
        var i = 0
        let n = count * 4
        while i < n {
            // BGRA:跳過 alpha(每 4 個的最後一個)
            if abs(Int(p[i]) - Int(q[i])) > t || abs(Int(p[i + 1]) - Int(q[i + 1])) > t || abs(Int(p[i + 2]) - Int(q[i + 2])) > t { return false }
            i += 4
        }
        return true
    }

    /// 把列號合併成整列寬的矩形(相鄰列併成一塊)
    static func bands(of rows: [Int], width: Int) -> [CGRect] {
        var out: [CGRect] = []
        var i = 0
        while i < rows.count {
            var j = i
            while j + 1 < rows.count, rows[j + 1] == rows[j] + 1 { j += 1 }
            out.append(CGRect(x: 0, y: rows[i], width: width, height: rows[j] - rows[i] + 1))
            i = j + 1
        }
        return out
    }
}
