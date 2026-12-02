import AppKit
import Foundation

/// 【負責人 A】輸出視窗:Google Meet 分享的就是這個視窗。
final class OutputPresenter: FramePresenting, @unchecked Sendable {
    private let compositor = Compositor()

    /// 遮蔽方式;在 open() 之前設定(擷取中不改,避免和繪製執行緒同時存取)
    var maskStyle: Compositor.MaskStyle {
        get { compositor.maskStyle }
        set { compositor.maskStyle = newValue }
    }
    private var window: NSWindow?
    private var contentLayerView: NSView?

    /// size 為被保護內容的大小(點);視窗會等比縮到螢幕放得下,畫面本身解析度不變
    @MainActor
    func open(size contentSize: CGSize) {
        close()
        let size = Self.fitted(contentSize)
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor     // 第一張驗證完成前一律全黑(fail-closed)
        view.layer?.contentsGravity = .resizeAspect

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "ShareSafe 分享視窗(請在 Meet 分享這個視窗)"
        w.contentView = view
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
        contentLayerView = view
    }

    var isOpen: Bool { window != nil }

    /// 換了保護的內容(例如換視窗):同一個視窗改比例,不關掉,Meet 的分享才不會斷
    @MainActor
    func resize(for contentSize: CGSize) {
        guard let window else { return open(size: contentSize) }
        window.setContentSize(Self.fitted(contentSize))
    }

    /// 等比縮到主螢幕可用範圍的 70% 以內
    @MainActor
    private static func fitted(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, let screen = NSScreen.main?.visibleFrame.size else { return size }
        let scale = min(1, screen.width * 0.7 / size.width, screen.height * 0.7 / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    @MainActor
    func close() {
        window?.close()
        window = nil
        contentLayerView = nil
    }

    func present(_ frame: CapturedFrame, masks: [CGRect], covers: [CGRect]) {
        guard let image = compositor.render(buffer: frame.buffer, masks: masks, covers: covers) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.contentLayerView?.layer?.contents = image
        }
    }
}
