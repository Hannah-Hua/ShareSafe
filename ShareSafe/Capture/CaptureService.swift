import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// 【負責人 A】用 ScreenCaptureKit 擷取使用者在系統選擇器選的視窗或整個螢幕,轉成 CapturedFrame 往下送。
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

    // MARK: 選定的內容

    /// 通知橫幅(右上角跳出的 LINE、Slack、Email 通知)與系統通知對話框是這兩個系統程式畫的
    static let notificationBundleIDs: Set<String> = ["com.apple.notificationcenterui", "com.apple.UserNotificationCenter"]

    /// 系統選擇器選「整個螢幕」時,改成「同一個螢幕、但排除 ShareSafe 自己的視窗」,
    /// 否則分享視窗會拍到自己,變成無限鏡像。選視窗時原樣使用(單一視窗擷取本來就拍不到通知)。
    /// hideNotifications:一併排除通知中心,通知跳出來時分享畫面上看到的是它後面的內容。
    /// 以 App 為單位排除,之後才跳出的通知也會被排除。
    static func protectedFilter(from picked: SCContentFilter, hideNotifications: Bool = true) async throws -> SCContentFilter {
        guard picked.style == .display else { return picked }
        // 通知中心平常沒有顯示中的視窗,要列出所有 App 才找得到它
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        var display: SCDisplay?
        if #available(macOS 15.2, *), let id = picked.includedDisplays.first?.displayID {
            display = content.displays.first { $0.displayID == id }
        }
        let size = picked.contentRect.size
        display = display
            ?? content.displays.first { CGFloat($0.width) == size.width && CGFloat($0.height) == size.height }
            ?? content.displays.first
        guard let display else { throw CaptureError.noDisplay }
        var excluded: Set<String> = [Bundle.main.bundleIdentifier ?? ""]
        if hideNotifications { excluded.formUnion(notificationBundleIDs) }
        let apps = content.applications.filter { excluded.contains($0.bundleIdentifier) }
        return SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
    }

    /// 給使用者看的名稱,例如「Excel — 客戶名單.xlsx」或「整個螢幕」
    static func describe(_ filter: SCContentFilter) -> String {
        if filter.style == .display { return "整個螢幕" }
        if #available(macOS 15.2, *), let w = filter.includedWindows.first {
            return [w.owningApplication?.applicationName, w.title].compactMap { $0 }.filter { !$0.isEmpty }
                .joined(separator: " — ")
        }
        return "所選視窗"
    }

    enum CaptureError: LocalizedError {
        case noDisplay
        var errorDescription: String? { "找不到要擷取的螢幕" }
    }

    // MARK: 開始 / 切換 / 停止

    func start(filter: SCContentFilter) async throws {
        await stop()
        seq = 0
        let s = SCStream(filter: filter, configuration: configuration(for: filter), delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    /// 擷取中換成另一個視窗 / 螢幕:沿用同一條 stream,分享視窗不用關掉重開(Meet 才不會斷)
    func update(filter: SCContentFilter) async throws {
        guard let s = stream else { return try await start(filter: filter) }
        try await s.updateConfiguration(configuration(for: filter))
        try await s.updateContentFilter(filter)
    }

    private func configuration(for filter: SCContentFilter) -> SCStreamConfiguration {
        let size = filter.contentRect.size          // 點
        let cfg = SCStreamConfiguration()
        cfg.width = max(1, Int(size.width * captureScale))
        cfg.height = max(1, Int(size.height * captureScale))
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.queueDepth = 6          // FrameGate 同時最多持有 2 張,留餘裕避免 buffer pool 被吃光
        cfg.showsCursor = false
        return cfg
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
