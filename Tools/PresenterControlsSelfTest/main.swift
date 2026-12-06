// 講者控制(ProtectionControls、ControlledDetector、GlobalHotKey)與固定遮蔽區合成的自動測試。在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/ExtensionDictionary.swift ShareSafe/Pipeline/Detector.swift \
//     ShareSafe/Pipeline/MaskRefiner.swift ShareSafe/Render/Compositor.swift \
//     ShareSafe/Controls/ProtectionControls.swift ShareSafe/Controls/GlobalHotKey.swift \
//     Tools/PresenterControlsSelfTest/main.swift -o /tmp/controls_selftest && /tmp/controls_selftest
// 全部通過時結束碼為 0,任何一項失敗為 1。

import CoreGraphics
import CoreVideo
import Foundation

var failures = 0
func report(_ ok: Bool, _ name: String, _ detail: String = "") {
    if !ok { failures += 1 }
    print("\(ok ? "通過" : "失敗")  \(name)\(detail.isEmpty ? "" : ":\(detail)")")
}
func near(_ a: CGPoint?, _ b: CGPoint, _ tol: CGFloat = 0.01) -> Bool {
    guard let a else { return false }
    return abs(a.x - b.x) <= tol && abs(a.y - b.y) <= tol
}

// MARK: - 分享視窗座標 → 畫面像素

// 畫面 2000×1000,視窗 1000×500:剛好縮一半,沒有黑邊。AppKit 座標左下角原點
let img = CGSize(width: 2000, height: 1000)
report(near(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 0, y: 500), viewSize: CGSize(width: 1000, height: 500), imageSize: img), CGPoint(x: 0, y: 0)),
       "視窗左上角 → 像素 (0,0)")
report(near(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 1000, y: 0), viewSize: CGSize(width: 1000, height: 500), imageSize: img), CGPoint(x: 2000, y: 1000)),
       "視窗右下角 → 像素 (2000,1000)")
report(near(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 250, y: 400), viewSize: CGSize(width: 1000, height: 500), imageSize: img), CGPoint(x: 500, y: 200)),
       "y 軸翻轉(AppKit 往上 → 像素往下)")
// 視窗比畫面高:上下有黑邊(1000×700,畫面顯示成 1000×500,上下各 100)
let tall = CGSize(width: 1000, height: 700)
report(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 500, y: 650), viewSize: tall, imageSize: img) == nil, "點在上方黑邊 → nil")
report(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 500, y: 50), viewSize: tall, imageSize: img) == nil, "點在下方黑邊 → nil")
report(near(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 500, y: 600), viewSize: tall, imageSize: img), CGPoint(x: 1000, y: 0)),
       "上下黑邊:畫面上緣中點")
// 視窗比畫面寬:左右有黑邊(1400×500,左右各 200)
let wide = CGSize(width: 1400, height: 500)
report(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 100, y: 250), viewSize: wide, imageSize: img) == nil, "點在左方黑邊 → nil")
report(near(ProtectionControls.pixelPoint(viewPoint: CGPoint(x: 200, y: 250), viewSize: wide, imageSize: img), CGPoint(x: 0, y: 500)),
       "左右黑邊:畫面左緣中點")
report(near(ProtectionControls.clampedPixelPoint(viewPoint: CGPoint(x: 50, y: 900), viewSize: wide, imageSize: img), CGPoint(x: 0, y: 0)),
       "拖曳到畫面外 → 夾到邊緣")

// MARK: - 比例座標

let unit = ProtectionControls.toUnit(CGRect(x: 500, y: 250, width: 1000, height: 500), size: img)
report(unit == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), "像素 → 比例", "\(unit)")
report(ProtectionControls.toPixels(unit, size: CGSize(width: 1000, height: 500)) == CGRect(x: 250, y: 125, width: 500, height: 250),
       "比例 → 另一個解析度的像素(擷取倍率改變也對得上)")
let clamped = ProtectionControls.clampUnit(CGRect(x: 0.8, y: -0.2, width: 0.5, height: 0.5))
report(abs(clamped.minX - 0.8) < 1e-9 && clamped.minY == 0 && abs(clamped.maxX - 1) < 1e-9 && abs(clamped.maxY - 0.3) < 1e-9,
       "超出畫面的部分裁掉", "\(clamped)")

// MARK: - 固定遮蔽區

let c = ProtectionControls()
c.addFixedRegion(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2))
c.addFixedRegion(CGRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2))
c.addFixedRegion(CGRect(x: 0.5, y: 0.5, width: 0, height: 0.3))      // 沒有面積,不加
report(c.fixedRegions.count == 2, "沒有面積的框不加入", "\(c.fixedRegions.count)")
report(c.fixedIndex(at: CGPoint(x: 0.25, y: 0.25)) == 1, "重疊時點到後畫的那塊")
report(c.fixedIndex(at: CGPoint(x: 0.15, y: 0.15)) == 0, "點到先畫的那塊")
report(c.fixedIndex(at: CGPoint(x: 0.9, y: 0.9)) == nil, "沒點到任何一塊")
c.removeFixedRegion(at: 0)
report(c.fixedRegions.count == 1 && c.fixedRegions[0].minX == 0.2, "刪除一塊")
c.removeFixedRegion(at: 5)
report(c.fixedRegions.count == 1, "刪除不存在的索引不當掉")

// MARK: - 不遮清單(ControlledDetector)

func fakeLine(_ text: String, y: CGFloat = 100) -> TextLine {
    TextLine(text: text, rect: CGRect(x: 0, y: y, width: CGFloat(text.count) * 10, height: 20)) { r in
        let lo = CGFloat(text.distance(from: text.startIndex, to: r.lowerBound))
        let hi = CGFloat(text.distance(from: text.startIndex, to: r.upperBound))
        return CGRect(x: lo * 10, y: y, width: (hi - lo) * 10, height: 20)
    }
}

let ctl = ProtectionControls()
let det = ControlledDetector(base: Detector(keywords: ["Falcon"]), controls: ctl)
let lines = [fakeLine("客服 support@acme.com 個人 alice@example.com"), fakeLine("Project Falcon 0912-345-678", y: 200)]
let before = det.maskBoxes(for: lines)
report(before.count >= 4, "解除前都有遮", "\(before.count) 個框")
report(before.allSatisfy { !$0.text.isEmpty }, "每個遮蔽框都記下遮了什麼字", before.map(\.text).joined(separator: ", "))
report(before.contains { $0.text == "support@acme.com" }, "記下的字是原樣")

// 使用者點到 support@acme.com 那個框
let hit = before.first { $0.text == "support@acme.com" }!
let found = ctl.box(at: CGPoint(x: hit.rect.midX, y: hit.rect.midY))
report(found?.text == "support@acme.com", "點擊位置找得到對應的字", found?.text ?? "nil")
report(ctl.box(at: CGPoint(x: 5000, y: 5000)) == nil, "點在沒有遮蔽框的地方 → nil")
report(!ctl.rects(matching: "SUPPORT@acme.com").isEmpty, "找同一段字的所有框(不分大小寫)")

ctl.allowlist = ["Support@Acme.com"]
let after = det.maskBoxes(for: lines)
report(!after.contains { $0.text == "support@acme.com" }, "不遮清單裡的字不再遮(不分大小寫)")
report(after.contains { $0.text == "alice@example.com" }, "其他 Email 照常遮")
report(after.contains { $0.kind == .phone } && after.contains { $0.kind == .keyword }, "電話、關鍵字照常遮")
report(det.maskBoxes(for: [fakeLine("support @acme.com")]).isEmpty, "OCR 多讀一個空白也算同一段字")
// 片段框只在解除的那段字裡面才拿掉:別人的 @acme.com 照常遮
let other = det.maskBoxes(for: [fakeLine("客服 support@acme.com 業務 bob@acme.com")])
report(other.contains { $0.text == "bob@acme.com" }, "同網域的其他 Email 照常遮", other.map(\.text).joined(separator: ", "))
report(!other.contains { $0.text == "support@acme.com" || ($0.text == "@acme.com" && $0.rect.minX < 250) },
       "解除的 Email 連片段框一起拿掉")
let dropRects = ctl.rects(matching: "support@acme.com")
report(dropRects.count >= 2, "要從畫面拿掉的框包含片段框", "\(dropRects.count) 個")
ctl.allowlist = []
report(det.maskBoxes(for: lines).contains { $0.text == "support@acme.com" }, "從不遮清單移除後恢復遮蔽")
ctl.allowlist = ["  ", ""]
report(ctl.allowlist.isEmpty, "空白不會進不遮清單(否則什麼都不遮)")
report(!ctl.isAllowed(""), "空字串不算在不遮清單")

// 最近結果有上限,不會無限長大
let many = ControlledDetector(base: Detector(), controls: ctl)
for _ in 0..<200 { _ = many.maskBoxes(for: (0..<20).map { fakeLine("a\($0)@example.com", y: CGFloat($0) * 30) }) }
report(ctl.box(at: CGPoint(x: 5, y: 10)) != nil, "連續 4000 個框後仍查得到最新的")
ctl.clearRecent()
report(ctl.box(at: CGPoint(x: 5, y: 10)) == nil, "清除最近結果(換保護對象時)")

// MARK: - 固定遮蔽區的合成(霧面 / 黑色色塊)

/// 白底,右上角那塊(固定遮蔽區)裡畫一個黑色方塊當作「字」
func pageBuffer(_ w: Int, _ h: Int) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
    let b = pb!
    CVPixelBufferLockBaseAddress(b, [])
    let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
    let bpr = CVPixelBufferGetBytesPerRow(b)
    memset(base, 255, bpr * h)
    for y in 15..<35 { for x in 280..<320 { let p = base + y * bpr + x * 4; p[0] = 0; p[1] = 0; p[2] = 0 } }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}
func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
    let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self) + (y * img.width + x) * 4   // 左上角原點
    return (Int(p[0]), Int(p[1]), Int(p[2]))
}
func isWhite(_ p: (Int, Int, Int)) -> Bool { p.0 >= 250 && p.1 >= 250 && p.2 >= 250 }
func isBlack(_ p: (Int, Int, Int)) -> Bool { p.0 <= 5 && p.1 <= 5 && p.2 <= 5 }

let fc = ProtectionControls()
fc.addFixedRegion(CGRect(x: 0.5, y: 0, width: 0.5, height: 0.25))       // 右上角那一塊(例如某一欄)
let buf = pageBuffer(400, 200)
let fixedPx = fc.fixedPixelRects(for: CGSize(width: 400, height: 200))
report(fixedPx == [CGRect(x: 200, y: 0, width: 200, height: 50)], "固定遮蔽區換成像素", "\(fixedPx)")

let frosted = Compositor()          // 預設霧面
if let out = frosted.render(buffer: buf, masks: [], covers: [], fixed: fixedPx) {
    report(isWhite(pixel(out, 300, 25)), "霧面:原本的黑色「字」被背景色(白)蓋掉", "\(pixel(out, 300, 25))")
    report(isWhite(pixel(out, 285, 18)), "霧面:字的邊角也蓋掉(固定區不縮小)", "\(pixel(out, 285, 18))")
    report(isWhite(pixel(out, 100, 25)), "霧面:固定區外不受影響")
} else {
    report(false, "Compositor 霧面輸出")
}

let solid = Compositor()
solid.maskStyle = .solid
if let out = solid.render(buffer: buf, masks: [], covers: [], fixed: fixedPx) {
    report(isBlack(pixel(out, 210, 5)), "黑色色塊:整塊實心黑(y 方向沒翻錯)", "\(pixel(out, 210, 5))")
    report(isBlack(pixel(out, 390, 45)), "黑色色塊:右下角也是黑(固定區不縮小)", "\(pixel(out, 390, 45))")
    report(isWhite(pixel(out, 100, 25)) && isWhite(pixel(out, 300, 150)), "黑色色塊:固定區外不受影響")
} else {
    report(false, "Compositor 黑色色塊輸出")
}

// MARK: - 全域快捷鍵

var fired = 0
let hk = GlobalHotKey(keyCode: GlobalHotKey.panicKeyCode, modifiers: GlobalHotKey.panicModifiers) { fired += 1 }
report(hk != nil, "註冊 \(GlobalHotKey.panicDisplay)")
let dup = GlobalHotKey(keyCode: GlobalHotKey.panicKeyCode, modifiers: GlobalHotKey.panicModifiers) { }
report(dup == nil, "同一組快捷鍵重複註冊會失敗(App 會改顯示「被佔用」)")

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)
