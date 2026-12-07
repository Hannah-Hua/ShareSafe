import AppKit
import Foundation

/// 【負責人 A】輸出視窗:Google Meet 分享的就是這個視窗。
///
/// 講者控制(B 加的,見 ProtectionControls):
///   • 暫停(緊急遮蔽):畫面立刻全黑,只顯示「畫面已暫停」;恢復時直接顯示最新一張已驗證的畫面
///   • 在視窗上拖曳:新增固定遮蔽區(和遮蔽框同一種遮法,預設霧面;不經過 OCR)
///   • 按住 ⌥ 點一下:點到固定遮蔽區就刪掉它;點到遮蔽框就交給 AppModel 解除誤遮
final class OutputPresenter: FramePresenting, @unchecked Sendable {
    private let compositor = Compositor()

    /// 遮蔽方式;在 open() 之前設定(擷取中不改,避免和繪製執行緒同時存取)
    var maskStyle: Compositor.MaskStyle {
        get { compositor.maskStyle }
        set { compositor.maskStyle = newValue }
    }
    /// open() 之前設定
    var controls: ProtectionControls?
    /// 使用者在分享視窗上框選完一塊區域(比例座標,左上角原點)
    var onRegionDrawn: (@MainActor (CGRect) -> Void)?
    /// 使用者按住 ⌥ 點一下(畫面像素座標、畫面大小)
    var onOptionClick: (@MainActor (CGPoint, CGSize) -> Void)?
    /// 分享視窗進入 / 離開全螢幕(包含使用者按視窗左上角綠色按鈕)
    var onFullScreenChange: (@MainActor (Bool) -> Void)?
    private var fullScreenObservers: [NSObjectProtocol] = []

    private var window: NSWindow?
    private var shareView: ShareView?

    // 最後一次送進來的畫面,給「改了固定遮蔽區 / 解除誤遮 / 取消暫停」時立刻重畫(畫面靜止時 FrameGate 不會再送)
    private let lastLock = NSLock()
    private var last: (frame: CapturedFrame, masks: [CGRect], covers: [CGRect])?
    private var renderSeq = 0
    // 以下只在主執行緒存取
    private var shownSeq = 0
    private var lastImage: CGImage?

    /// size 為被保護內容的大小(點);視窗會等比縮到螢幕放得下,畫面本身解析度不變
    @MainActor
    func open(size contentSize: CGSize) {
        close()
        let size = Self.fitted(contentSize)
        let view = ShareView(frame: NSRect(origin: .zero, size: size))
        view.presenter = self

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "ShareSafe 分享視窗(請在 Meet 分享這個視窗)"
        w.contentView = view
        w.isReleasedWhenClosed = false
        // 可以全螢幕:Meet 分享單一視窗時會連標題列一起拍,全螢幕就只剩畫面內容
        w.collectionBehavior = [.fullScreenPrimary]
        w.center()
        fullScreenObservers = [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onFullScreenChange?(name == NSWindow.didEnterFullScreenNotification) }
            }
        }
        w.makeKeyAndOrderFront(nil)
        window = w
        shareView = view
        view.showPaused(controls?.paused ?? false)
    }

    var isOpen: Bool { window != nil }

    /// 把分享視窗叫到最前面(縮到 Dock 的也還原),讓使用者可以直接在上面框選或 ⌥ 點擊
    @MainActor
    func bringToFront() {
        guard let window else { return }
        window.bringToFront()
    }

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

    var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) ?? false }

    /// 分享視窗切換全螢幕(全螢幕時佔一個獨立的桌面,Meet 照樣分享得到)
    @MainActor
    func toggleFullScreen() {
        guard let window else { return }
        window.bringToFront()
        window.toggleFullScreen(nil)
    }

    @MainActor
    func close() {
        fullScreenObservers.forEach(NotificationCenter.default.removeObserver)
        fullScreenObservers = []
        if isFullScreen { onFullScreenChange?(false) }
        window?.close()
        window = nil
        shareView = nil
        lastLock.withLock { last = nil }
        lastImage = nil
    }

    func present(_ frame: CapturedFrame, masks: [CGRect], covers: [CGRect]) {
        lastLock.withLock { last = (frame, masks, covers) }
        render(frame, masks: masks, covers: covers)
    }

    /// 用最後一張畫面重畫。dropping:要從遮蔽框裡拿掉的位置(剛解除的誤遮)
    @MainActor
    func refresh(dropping: [CGRect] = []) {
        guard let snap = lastLock.withLock({ () -> (frame: CapturedFrame, masks: [CGRect], covers: [CGRect])? in
            guard var l = last else { return nil }
            if !dropping.isEmpty { l.masks.removeAll { dropping.contains($0) } }
            last = l
            return l
        }) else { return }
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            render(snap.frame, masks: snap.masks, covers: snap.covers)
        }
    }

    /// 暫停 / 恢復(緊急遮蔽)。暫停時 Compositor 照常算,只是不顯示;恢復時直接顯示最新的那張
    @MainActor
    func setPaused(_ paused: Bool) {
        controls?.paused = paused
        shareView?.showPaused(paused)
        if !paused, let lastImage { shareView?.layer?.contents = lastImage }
    }

    /// 現在畫面的像素大小(還沒有畫面時 nil)
    var frameSize: CGSize? { lastLock.withLock { last?.frame.size } }

    private func render(_ frame: CapturedFrame, masks: [CGRect], covers: [CGRect]) {
        let seq = lastLock.withLock { () -> Int in renderSeq += 1; return renderSeq }
        let fixed = controls?.fixedPixelRects(for: frame.size) ?? []
        guard let image = compositor.render(buffer: frame.buffer, masks: masks, covers: covers, fixed: fixed) else { return }
        DispatchQueue.main.async { [weak self] in
            // 晚算完的舊畫面不能蓋掉新畫面
            guard let self, seq > self.shownSeq else { return }
            self.shownSeq = seq
            self.lastImage = image
            if !(self.controls?.paused ?? false) { self.shareView?.layer?.contents = image }
        }
    }

    // MARK: 滑鼠

    @MainActor
    fileprivate func regionDrawn(from a: CGPoint, to b: CGPoint, in view: NSView) {
        guard let size = frameSize,
              let p = ProtectionControls.clampedPixelPoint(viewPoint: a, viewSize: view.bounds.size, imageSize: size),
              let q = ProtectionControls.clampedPixelPoint(viewPoint: b, viewSize: view.bounds.size, imageSize: size)
        else { return }
        let px = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
        onRegionDrawn?(ProtectionControls.toUnit(px, size: size))
    }

    @MainActor
    fileprivate func optionClicked(at p: CGPoint, in view: NSView) {
        guard let size = frameSize,
              let px = ProtectionControls.pixelPoint(viewPoint: p, viewSize: view.bounds.size, imageSize: size)
        else { return }
        onOptionClick?(px, size)
    }
}

/// 分享視窗的內容:顯示合成後的畫面、暫停提示、拖曳中的框
private final class ShareView: NSView {
    weak var presenter: OutputPresenter?
    private let pausedLayer = CATextLayer()
    private let dragLayer = CAShapeLayer()
    private var dragStart: CGPoint?
    /// 拖曳距離小於這個值(點)當成點一下
    private static let minDrag: CGFloat = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor     // 第一張驗證完成前一律全黑(fail-closed)
        layer?.contentsGravity = .resizeAspect

        pausedLayer.string = "畫面已暫停"
        pausedLayer.font = NSFont.systemFont(ofSize: 0, weight: .semibold)
        pausedLayer.fontSize = 22
        pausedLayer.foregroundColor = NSColor(white: 0.6, alpha: 1).cgColor
        pausedLayer.alignmentMode = .center
        pausedLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        pausedLayer.isHidden = true
        layer?.addSublayer(pausedLayer)

        dragLayer.fillColor = NSColor.white.withAlphaComponent(0.45).cgColor
        dragLayer.strokeColor = NSColor.systemYellow.cgColor
        dragLayer.lineWidth = 2
        dragLayer.lineDashPattern = [6, 4]
        dragLayer.isHidden = true
        layer?.addSublayer(dragLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pausedLayer.frame = CGRect(x: 0, y: bounds.midY - 16, width: bounds.width, height: 32)
        CATransaction.commit()
    }

    func showPaused(_ paused: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if paused { layer?.contents = nil }
        pausedLayer.isHidden = !paused
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = convert(event.locationInWindow, from: nil)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dragLayer.path = CGPath(rect: CGRect(x: min(start.x, p.x), y: min(start.y, p.y),
                                             width: abs(p.x - start.x), height: abs(p.y - start.y)), transform: nil)
        dragLayer.isHidden = false
        CATransaction.commit()
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; dragLayer.isHidden = true }
        guard let start = dragStart else { return }
        let end = convert(event.locationInWindow, from: nil)
        if abs(end.x - start.x) >= Self.minDrag || abs(end.y - start.y) >= Self.minDrag {
            presenter?.regionDrawn(from: start, to: end, in: self)
        } else if event.modifierFlags.contains(.option) {
            presenter?.optionClicked(at: end, in: self)
        }
    }
}
