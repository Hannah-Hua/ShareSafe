import AppKit
import ScreenCaptureKit
import SwiftUI

/// 把 擷取 → FrameGate → 輸出視窗 接起來。
@MainActor
final class AppModel: ObservableObject {
    @Published var windows: [SCWindow] = []
    @Published var selectedWindowID: CGWindowID?
    @Published var keywordsText = ""
    @Published var captureScale: CGFloat = 2
    @Published var status = "尚未開始"
    @Published var running = false
    @Published var hasPermission = CGPreflightScreenCaptureAccess()

    private let capture = CaptureService()
    private let presenter = OutputPresenter()
    private var gate: FrameGate?

    func requestPermission() {
        hasPermission = CGRequestScreenCaptureAccess()
        if !hasPermission { status = "請到「系統設定 → 隱私權與安全性 → 螢幕錄製」允許 ShareSafe,然後重新開啟 App" }
    }

    func refreshWindows() async {
        hasPermission = CGPreflightScreenCaptureAccess()
        guard hasPermission else { status = "尚未取得螢幕錄製權限"; return }
        do {
            windows = try await CaptureService.availableWindows()
            if selectedWindowID == nil || !windows.contains(where: { $0.windowID == selectedWindowID }) {
                selectedWindowID = windows.first?.windowID
            }
        } catch {
            status = "列出視窗失敗:\(error.localizedDescription)"
        }
    }

    func start() async {
        guard let window = windows.first(where: { $0.windowID == selectedWindowID }) else { return }

        let keywords = keywordsText
            .split(whereSeparator: { ",，\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let metrics = MetricsLogger()
        let gate = FrameGate(ocr: OCRService(),
                             detector: Detector(keywords: keywords),
                             presenter: presenter,
                             metrics: metrics)
        self.gate = gate

        capture.onFrame = { frame in Task { await gate.submit(frame) } }
        capture.onStop = { [weak self] error in
            Task { @MainActor in
                self?.running = false
                self?.status = error.map { "擷取中斷:\($0.localizedDescription)" } ?? "已停止"
            }
        }

        do {
            presenter.open(size: window.frame.size)
            capture.captureScale = captureScale
            try await capture.start(window: window)
            running = true
            status = "執行中(\(Int(captureScale))x),CSV:\(metrics.fileURL?.path ?? "-")"
        } catch {
            presenter.close()
            let ns = error as NSError
            status = "啟動失敗:\(error.localizedDescription)(\(ns.domain) \(ns.code))"
            print("ShareSafe start failed:", ns)
        }
    }

    func stop() async {
        await capture.stop()
        presenter.close()
        gate = nil
        running = false
        status = "已停止"
    }
}
