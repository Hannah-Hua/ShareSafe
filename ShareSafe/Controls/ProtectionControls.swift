import CoreGraphics
import Foundation

/// 講者在會議中的即時控制:暫停畫面、固定遮蔽區、不遮清單。
/// 擷取執行緒(輸出視窗繪製)、FrameGate(Detector)、主執行緒(UI)都會讀寫,所以全部用 lock 保護。
///
/// 座標:固定遮蔽區存成 0~1 的比例(左上角原點),跟著畫面大小換算成像素,擷取倍率改變也對得上。
final class ProtectionControls: @unchecked Sendable {
    private let lock = NSLock()
    private var _paused = false
    private var _fixed: [CGRect] = []
    private var _allow: Set<String> = []
    /// 最近幾次 Detector 的結果(新的在前),用來查「使用者點到的是哪個遮蔽框、遮的是什麼字」。
    /// gen:第幾次呼叫 Detector,越大越新
    private var _recent: [(box: MaskBox, gen: Int)] = []
    private var gen = 0
    private static let recentLimit = 1500

    /// 暫停中:分享視窗全黑,不顯示任何畫面(緊急遮蔽)
    var paused: Bool {
        get { lock.withLock { _paused } }
        set { lock.withLock { _paused = newValue } }
    }

    /// 固定遮蔽區(比例座標);不經過 OCR,一律遮住
    var fixedRegions: [CGRect] {
        get { lock.withLock { _fixed } }
        set { lock.withLock { _fixed = newValue.map(Self.clampUnit).filter { !$0.isEmpty } } }
    }

    /// 不遮清單(已經用 key() 正規化)
    var allowlist: Set<String> {
        get { lock.withLock { _allow } }
        set { lock.withLock { _allow = Set(newValue.map(Self.key).filter { !$0.isEmpty }) } }
    }

    // MARK: 不遮清單

    /// 比對用的鍵:不分大小寫、忽略空白(OCR 常在字中間多讀或少讀空白)
    static func key(_ text: String) -> String {
        String(text.lowercased().filter { !$0.isWhitespace })
    }

    func isAllowed(_ text: String) -> Bool {
        let k = Self.key(text)
        return !k.isEmpty && lock.withLock { _allow.contains(k) }
    }

    // MARK: 最近的遮蔽框

    func record(_ boxes: [MaskBox]) {
        guard !boxes.isEmpty else { return }
        lock.withLock {
            gen += 1
            _recent = Array((boxes.map { ($0, gen) } + _recent).prefix(Self.recentLimit))
        }
    }

    func clearRecent() {
        lock.withLock { _recent.removeAll() }
    }

    /// 像素座標 p 落在哪個遮蔽框裡:取最新那次結果,重疊時取面積最大的。
    /// 同一個 Email 常同時有「完整」和「片段」(@acme.com)兩個框,使用者要解除的是完整那段
    func box(at p: CGPoint) -> MaskBox? {
        lock.withLock {
            _recent.filter { $0.box.rect.contains(p) && !$0.box.text.isEmpty }
                .max { ($0.gen, area($0.box.rect)) < ($1.gen, area($1.box.rect)) }?.box
        }
    }

    /// 解除 text 後要立刻從畫面拿掉的遮蔽框:同一段字的框,加上落在它們裡面的片段框
    func rects(matching text: String) -> [CGRect] {
        let k = Self.key(text)
        return lock.withLock {
            let rects = _recent.map(\.box.rect)
            let same = _recent.filter { Self.key($0.box.text) == k }.map(\.box.rect)
            return rects.filter { r in same.contains { Self.isInside(r, $0) } }
        }
    }

    /// r 有 80% 以上的面積落在 outer 裡
    static func isInside(_ r: CGRect, _ outer: CGRect) -> Bool {
        let i = r.intersection(outer)
        return !i.isNull && i.width * i.height >= 0.8 * r.width * r.height
    }

    private func area(_ r: CGRect) -> CGFloat { r.width * r.height }

    // MARK: 固定遮蔽區

    func fixedPixelRects(for size: CGSize) -> [CGRect] {
        fixedRegions.map { Self.toPixels($0, size: size) }
    }

    /// 比例座標 p 落在哪個固定遮蔽區(後畫的在上面,先找後面的)
    func fixedIndex(at p: CGPoint) -> Int? {
        let regions = fixedRegions
        return regions.indices.reversed().first { regions[$0].contains(p) }
    }

    func addFixedRegion(_ r: CGRect) {
        let c = Self.clampUnit(r)
        guard !c.isEmpty else { return }
        lock.withLock { _fixed.append(c) }
    }

    func removeFixedRegion(at i: Int) {
        lock.withLock { if _fixed.indices.contains(i) { _fixed.remove(at: i) } }
    }

    // MARK: 座標換算(純函式,有自動測試)

    static func clampUnit(_ r: CGRect) -> CGRect {
        let c = r.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return c.isNull ? .zero : c
    }

    static func toPixels(_ unit: CGRect, size: CGSize) -> CGRect {
        CGRect(x: unit.minX * size.width, y: unit.minY * size.height,
               width: unit.width * size.width, height: unit.height * size.height).integral
    }

    static func toUnit(_ pixels: CGRect, size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        return clampUnit(CGRect(x: pixels.minX / size.width, y: pixels.minY / size.height,
                                width: pixels.width / size.width, height: pixels.height / size.height))
    }

    /// 輸出視窗上的一點 → 畫面像素(左上角原點)。
    /// 視窗用等比縮放(contentsGravity = resizeAspect)顯示畫面,四周可能有黑邊;點在黑邊上回傳 nil。
    /// viewPoint 是 AppKit 座標(左下角原點)。
    static func pixelPoint(viewPoint p: CGPoint, viewSize v: CGSize, imageSize img: CGSize) -> CGPoint? {
        guard v.width > 0, v.height > 0, img.width > 0, img.height > 0 else { return nil }
        let scale = min(v.width / img.width, v.height / img.height)
        let ox = (v.width - img.width * scale) / 2, oy = (v.height - img.height * scale) / 2
        let x = (p.x - ox) / scale
        let y = (v.height - p.y - oy) / scale
        guard x >= 0, y >= 0, x <= img.width, y <= img.height else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// 同上,但點在黑邊時夾到畫面邊緣(拖曳框選時,拖出畫面外仍然有效)
    static func clampedPixelPoint(viewPoint p: CGPoint, viewSize v: CGSize, imageSize img: CGSize) -> CGPoint? {
        guard v.width > 0, v.height > 0, img.width > 0, img.height > 0 else { return nil }
        let scale = min(v.width / img.width, v.height / img.height)
        let ox = (v.width - img.width * scale) / 2, oy = (v.height - img.height * scale) / 2
        let x = min(max((p.x - ox) / scale, 0), img.width)
        let y = min(max((v.height - p.y - oy) / scale, 0), img.height)
        return CGPoint(x: x, y: y)
    }
}

/// 包住真正的 Detector:記下每次的遮蔽框(含遮了什麼字),並拿掉使用者解除的誤遮。
/// FrameGate 不需要知道這件事,照常呼叫 maskBoxes。
struct ControlledDetector: Detecting {
    let base: Detecting
    let controls: ProtectionControls

    func maskBoxes(for lines: [TextLine]) -> [MaskBox] {
        let all = base.maskBoxes(for: lines)
        // 解除的那段字,連同落在它裡面的片段框(例如 Email 的 @acme.com)一起拿掉;同樣的片段出現在別處照常遮
        let allowed = all.filter { controls.isAllowed($0.text) }.map(\.rect)
        let boxes = allowed.isEmpty ? all : all.filter { b in !allowed.contains { ProtectionControls.isInside(b.rect, $0) } }
        controls.record(boxes)
        return boxes
    }
}
