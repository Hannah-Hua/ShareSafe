import CoreFoundation
import Foundation

/// 【負責人 C】fail-closed 閘門:決定「哪些像素可以送出」。
///
/// 目前是 M1:整幀閘門(最簡單、保證安全)
///   - 每次只處理最新一幀;OCR 進行中新來的幀只保留最新一張,其餘丟掉
///   - 只有「整幀 OCR 完成並套用遮蔽框」之後才會呼叫 presenter
///   - OCR 失敗 / 逾時 → 不輸出,輸出視窗維持上一張已處理的畫面(凍結)
///
/// M2(TODO):三狀態
///   - .stable    dirtyRects 為空 → 沿用既有遮蔽框
///   - .scrolling MotionEstimator 成功 → 遮蔽框與 CoverageMap 跟著位移,
///                新露出的那條用 covers 蓋住,只對該條(+一行重疊)OCR,完成後才揭開
///   - .frozen    位移估計失敗 / dirtyRects 面積過大 / 換頁 → 維持上一張已驗證畫面,
///                整幀 OCR 完成再切換
enum GateState: String, Sendable {
    case stable, scrolling, frozen
}

actor FrameGate {
    private let ocr: OCRProviding
    private let detector: Detecting
    private let presenter: FramePresenting
    private let metrics: MetricsLogger

    private var latest: CapturedFrame?
    private var busy = false
    private var hasPresented = false

    init(ocr: OCRProviding, detector: Detecting, presenter: FramePresenting, metrics: MetricsLogger) {
        self.ocr = ocr
        self.detector = detector
        self.presenter = presenter
        self.metrics = metrics
    }

    /// 由 CaptureService 的 onFrame 呼叫
    func submit(_ frame: CapturedFrame) {
        latest = frame
        guard !busy else { return }
        busy = true
        Task { await self.drain() }
    }

    private func drain() async {
        while let frame = latest {
            latest = nil
            // 畫面沒變且已經輸出過 → 不用再處理
            if frame.dirtyRects.isEmpty && hasPresented { continue }
            await process(frame)
        }
        busy = false
    }

    private func process(_ frame: CapturedFrame) async {
        let t0 = CFAbsoluteTimeGetCurrent()
        let size = frame.size
        let width = Int(size.width)
        let height = Int(size.height)
        do {
            let lines = try await ocr.recognize(frame.buffer, roi: nil)
            let t1 = CFAbsoluteTimeGetCurrent()
            let boxes = detector.maskBoxes(for: lines)
            presenter.present(frame, masks: boxes.map(\.rect), covers: [])
            hasPresented = true
            let t2 = CFAbsoluteTimeGetCurrent()
            metrics.log(seq: frame.seq, state: GateState.frozen.rawValue,
                        width: width, height: height,
                        ocrMs: (t1 - t0) * 1000, totalMs: (t2 - t0) * 1000,
                        captureTime: frame.timestamp, masks: boxes.count, note: "")
        } catch {
            // fail-closed:失敗就什麼都不送
            metrics.log(seq: frame.seq, state: GateState.frozen.rawValue,
                        width: width, height: height,
                        ocrMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000, totalMs: 0,
                        captureTime: frame.timestamp, masks: 0, note: "OCR error: \(error.localizedDescription)")
        }
    }
}
