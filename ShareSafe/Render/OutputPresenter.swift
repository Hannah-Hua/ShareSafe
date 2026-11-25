import AppKit
import Foundation

/// 【負責人 A】輸出視窗:Google Meet 分享的就是這個視窗。
final class OutputPresenter: FramePresenting, @unchecked Sendable {
    private let compositor = Compositor()
    private var window: NSWindow?
    private var contentLayerView: NSView?

    /// size 為視窗內容大小(點)
    @MainActor
    func open(size: CGSize) {
        close()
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
