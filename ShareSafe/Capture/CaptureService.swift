import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// 【負責人 A】用 ScreenCaptureKit 擷取單一視窗,轉成 CapturedFrame 往下送。
final class CaptureService: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {

    /// 擷取倍率:1 = 以「點」為單位的解析度(OCR 較快);2 = retina 原生(小字較清楚)。
    /// 現在由 AppModel 在每次 start() 前從 UI 選的值帶入,不用改程式碼重新編譯就能切換測試。
    /// 實測後預設選 2x:小字清楚很多,OCR 耗時只多 15–20%,可接受(詳見分工表「決定 captureScale 要用多少」結論)。
    var captureScale: CGFloat = 2

    var onFrame: (@Sendable (CapturedFrame) -> Void)?
    var onStop: (@Sendable (Error?) -> Void)?

    private var stream: SCStream?
    private var seq: UInt64 = 0
    private let queue = DispatchQueue(label: "sharesafe.capture", qos: .userInteractive)

    // MARK: 視窗列表

    static func availableWindows() async throws -> [SCWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let me = Bundle.main.bundleIdentifier
        return content.windows.filter {
            $0.frame.width > 100 && $0.frame.height > 100
                && ($0.title ?? "").isEmpty == false
                && $0.owningApplication != nil
                && $0.owningApplication?.bundleIdentifier != me
        }
    }

    // MARK: 開始 / 停止

    func start(window: SCWindow) async throws {
        await stop()
        seq = 0

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.width = max(1, Int(window.frame.width * captureScale))
        cfg.height = max(1, Int(window.frame.height * captureScale))
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.queueDepth = 6          // FrameGate 同時最多持有 2 張,留餘裕避免 buffer pool 被吃光
        cfg.showsCursor = false

        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        guard let s = stream else { return }
        stream = nil
        try? await s.stopCapture()
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }

        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let raw = info[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete,        // .idle 等狀態沒有新畫面
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }

        // 實測(單一視窗擷取,1x/2x 皆同):只要內容有變,dirtyRects 一律回報整張畫面,
        // 不會給局部範圍,所以無法判斷原點方向,M2 也不能靠它找變動區域,要自己比對前後幀。
        var dirty: [CGRect] = []
        if let arr = info[.dirtyRects] as? [[String: Any]] {
            dirty = arr.compactMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
        }

        seq += 1
        onFrame?(CapturedFrame(buffer: pixelBuffer,
                               seq: seq,
                               dirtyRects: dirty,
                               timestamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)))
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
        onStop?(error)
    }
}
