// 遮蔽框精修(MaskRefiner)與霧面遮法(Compositor)的測試。需要跑 Vision,約 5 秒。在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/OCRService.swift ShareSafe/Pipeline/ExtensionDictionary.swift ShareSafe/Pipeline/Detector.swift \
//     ShareSafe/Pipeline/MaskRefiner.swift ShareSafe/Render/Compositor.swift \
//     Tools/MaskRenderSelfTest/main.swift -o /tmp/mask_selftest && /tmp/mask_selftest [輸出比較圖.png]
// 全部通過時結束碼為 0。給了路徑就輸出「原圖 / 舊版黑框 / 新版霧面」上下對照圖。

import AppKit
import CoreImage
import CoreText
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

let width = 1400
let height = 420

struct Glyphs {
    let text: String
    /// 每個字元的 x 範圍(像素),由 CoreText 量測
    let xs: [Range<CGFloat>]
    let top: CGFloat
    let lineHeight: CGFloat
}

func makeBuffer(_ fill: (UnsafeMutablePointer<UInt8>, Int) -> Void) -> CVPixelBuffer {
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
    let b = out!
    CVPixelBufferLockBaseAddress(b, [])
    fill(CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRow(b))
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

/// 底色 background、字色 ink(預設白底深灰字,像 GitHub 頁面);回傳每行每個字元的位置
func render(_ items: [(String, CGFloat, CGFloat, CGFloat)],
            background: CGColor = CGColor(gray: 1, alpha: 1),
            ink: CGColor = CGColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 1)) -> (CVPixelBuffer, [Glyphs]) {
    var glyphs: [Glyphs] = []
    let buffer = makeBuffer { base, bpr in
        let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bpr,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(background)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (text, x, top, size) in items {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: ink]))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            ctx.textPosition = CGPoint(x: x, y: CGFloat(height) - top - ascent)
            CTLineDraw(line, ctx)
            let ns = text as NSString
            let xs = (0..<ns.length).map { i in
                (x + CTLineGetOffsetForStringIndex(line, i, nil))..<(x + CTLineGetOffsetForStringIndex(line, i + 1, nil))
            }
            glyphs.append(Glyphs(text: text, xs: xs, top: top, lineHeight: ascent + descent))
        }
    }
    return (buffer, glyphs)
}

func ocr(_ buffer: CVPixelBuffer) -> [TextLine] {
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var lines: [TextLine] = []
    Task { lines = (try? await OCRService().recognize(buffer, roi: nil)) ?? []; sem.signal() }
    sem.wait()
    return lines
}

var failures = 0
func report(_ ok: Bool, _ name: String, _ detail: String) {
    if !ok { failures += 1 }
    print("\(ok ? "通過" : "失敗")  \(name):\(detail)")
}
func fmt(_ r: CGRect) -> String { String(format: "x %.0f–%.0f (寬 %.0f)", r.minX, r.maxX, r.width) }

// MARK: - 1. 關鍵字「a」:框要剛好蓋住 a,不吃到隔壁字母

let (page, lines) = render([
    ("Branches", 60, 40, 56),
    ("Search branches", 60, 130, 56),
    ("Tel 0912-345-678 ok", 60, 230, 56),
])
let ocrLines = ocr(page)
let detector = Detector(keywords: ["a"])
let rawBoxes = detector.maskBoxes(for: ocrLines)
let refined = rawBoxes.map { MaskRefiner.refine($0.rect, in: page) }

/// 第 li 行第 ci 個字元的真實 x 範圍
func glyph(_ li: Int, _ ci: Int) -> Range<CGFloat> { lines[li].xs[ci] }
let targets: [(String, Int, Int)] = [("Branches 的 a", 0, 2), ("Search 的 a", 1, 2), ("branches 的 a", 1, 9)]
for (name, li, ci) in targets {
    let g = glyph(li, ci)
    let lineY = lines[li].top + lines[li].lineHeight / 2
    guard let i = refined.indices.first(where: { refined[$0].midY > lineY - 40 && refined[$0].midY < lineY + 40
        && refined[$0].midX > g.lowerBound - 10 && refined[$0].midX < g.upperBound + 10 }) else {
        report(false, name, "找不到對應的遮蔽框(OCR:\(ocrLines.map(\.text)))"); continue
    }
    let r = refined[i]
    let prev = glyph(li, ci - 1), next = glyph(li, ci + 1)
    // 蓋住整個 a(容許 1 px 反鋸齒誤差),且不超過前後字母的中線
    let covers = r.minX <= g.lowerBound + 1 && r.maxX >= g.upperBound - 1
    let tight = r.minX > (prev.lowerBound + prev.upperBound) / 2 && r.maxX < (next.lowerBound + next.upperBound) / 2
    report(covers && tight, name, "a 在 x \(Int(g.lowerBound))–\(Int(g.upperBound)),原框 \(fmt(rawBoxes[i].rect)) → 精修 \(fmt(r))")
}

// MARK: - 2. 電話號碼:精修後整串都要蓋住

let phoneDetector = Detector()
if let box = phoneDetector.maskBoxes(for: ocrLines).first(where: { $0.kind == .phone }) {
    let r = MaskRefiner.refine(box.rect, in: page)
    let first = glyph(2, 4), last = glyph(2, 15)          // "0" 到最後的 "8"
    let ok = r.minX <= first.lowerBound + 1 && r.maxX >= last.upperBound - 1
    report(ok, "電話整串", "號碼在 x \(Int(first.lowerBound))–\(Int(last.upperBound)),原框 \(fmt(box.rect)) → 精修 \(fmt(r))")
} else { report(false, "電話整串", "沒偵測到電話") }

// MARK: - 3. 背景太複雜(雜訊)→ 原框不動

var seed: UInt64 = 7
let noise = makeBuffer { base, bpr in
    for y in 0..<height { for x in 0..<width {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let v = UInt8(truncatingIfNeeded: seed >> 33)
        let p = base + y * bpr + x * 4; p[0] = v; p[1] = v; p[2] = v; p[3] = 255
    } }
}
let noiseBox = CGRect(x: 300, y: 100, width: 200, height: 60)
report(MaskRefiner.refine(noiseBox, in: noise) == noiseBox, "雜訊背景不縮", "回傳 \(fmt(MaskRefiner.refine(noiseBox, in: noise)))")

// 空白區域(沒有墨水)→ 原框不動
let blankBox = CGRect(x: 1000, y: 40, width: 120, height: 60)
report(MaskRefiner.refine(blankBox, in: page) == blankBox, "空白區不縮", "回傳 \(fmt(MaskRefiner.refine(blankBox, in: page)))")

// MARK: - 4. 霧面:框內只剩單一顏色(不留字形),框外和原圖一樣

func pixels(_ img: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: width * height * 4)
    let ctx = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
    return data
}
let compositor = Compositor()
let phoneBox = phoneDetector.maskBoxes(for: ocrLines).filter { $0.kind == .phone }.map(\.rect)
let frostedImg = compositor.render(buffer: page, masks: phoneBox, covers: [])!
let original = pixels(Compositor().renderPlain(page))
let out = pixels(frostedImg)
if let r = phoneBox.first.map({ MaskRefiner.refine($0, in: page) }) {
    var lo = 255, hi = 0
    for y in Int(r.minY) + 1..<Int(r.maxY) - 1 { for x in Int(r.minX) + 1..<Int(r.maxX) - 1 {
        let v = Int(out[(y * width + x) * 4]); lo = min(lo, v); hi = max(hi, v)
    } }
    report(hi - lo <= 1, "霧面框內單一顏色", "框內亮度 \(lo)–\(hi)(字還在的話會差好幾階)")
    let sample = (Int(r.minY) + Int(r.maxY)) / 2 * width * 4 + Int(r.midX) * 4
    report(out[sample] >= 253, "霧面等於周圍背景色(白底)", "框中央 \(out[sample]),背景 255")
    var diff = 0
    for y in 0..<height { for x in 0..<width where !r.insetBy(dx: -1, dy: -1).contains(CGPoint(x: x, y: y)) {
        let i = (y * width + x) * 4
        if abs(Int(out[i]) - Int(original[i])) > 2 { diff += 1 }
    } }
    report(diff == 0, "框外不變", "\(diff) 個像素不同")
}

// 多個框一起合成(實際使用的情況)時,電話框也必須是單一顏色
let multi = pixels(compositor.render(buffer: page, masks: rawBoxes.map(\.rect), covers: [])!)
if let r = phoneBox.first.map({ MaskRefiner.refine($0, in: page) }) {
    var lo = 255, hi = 0
    for y in Int(r.minY) + 1..<Int(r.maxY) - 1 { for x in Int(r.minX) + 1..<Int(r.maxX) - 1 {
        let v = Int(multi[(y * width + x) * 4]); lo = min(lo, v); hi = max(hi, v)
    } }
    report(hi - lo <= 1, "多框合成時電話框單一顏色", "框內亮度 \(lo)–\(hi),共 \(rawBoxes.count) 個框")
}

// 霧面在其他底色上:框要等於該底色(看周圍背景,不是看字的顏色)
let themes: [(String, UInt32, UInt32)] = [("淺灰底", 0xF6F8FA, 0x1F2328), ("深色主題", 0x0D1117, 0xE6EDF3)]
for (name, bgHex, inkHex) in themes {
    func cg(_ h: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
    }
    let (buf, _) = render([("Tel 0912-345-678 ok", 60, 120, 56)], background: cg(bgHex), ink: cg(inkHex))
    guard let box = phoneDetector.maskBoxes(for: ocr(buf)).first(where: { $0.kind == .phone }) else {
        report(false, "霧面(\(name))", "沒偵測到電話"); continue
    }
    let px = pixels(compositor.render(buffer: buf, masks: [box.rect], covers: [])!)
    let r = MaskRefiner.refine(box.rect, in: buf)
    var worst = 0
    let want = [Int(bgHex >> 16 & 0xFF), Int(bgHex >> 8 & 0xFF), Int(bgHex & 0xFF)]
    for y in Int(r.minY) + 1..<Int(r.maxY) - 1 { for x in Int(r.minX) + 1..<Int(r.maxX) - 1 {
        let i = (y * width + x) * 4
        for c in 0..<3 { worst = max(worst, abs(Int(px[i + c]) - want[c])) }
    } }
    report(worst <= 2, "霧面等於周圍背景色(\(name))", "框內每個像素與底色最多差 \(worst)")
}

// MARK: - 5. 效能:2x 擷取常見大小、200 個框

let big = CGRect(x: 0, y: 0, width: width, height: height)
let many = (0..<200).map { i in CGRect(x: CGFloat(i % 20) * 68, y: CGFloat(i / 20) * 40, width: 60, height: 32) }.map { $0.intersection(big) }
let t0 = Date()
for _ in 0..<5 { _ = compositor.render(buffer: page, masks: many, covers: []) }
print(String(format: "\n%dx%d、200 個框:精修 + 霧面合成平均 %.1f ms", width, height, Date().timeIntervalSince(t0) * 200))

// MARK: - 比較圖

if CommandLine.arguments.count > 1 {
    let old = Compositor(); old.maskStyle = .solid; old.refineMasks = false
    let shots = [old.renderPlain(page), old.render(buffer: page, masks: rawBoxes.map(\.rect), covers: [])!,
                 compositor.render(buffer: page, masks: rawBoxes.map(\.rect), covers: [])!]
    let ctx = CGContext(data: nil, width: width, height: height * 3 + 20, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height * 3 + 20))
    for (i, img) in shots.enumerated() {
        ctx.draw(img, in: CGRect(x: 0, y: (2 - i) * (height + 10), width: width, height: height))
    }
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    print("比較圖(上:原圖、中:舊版黑框、下:新版霧面):\(url.path)")
}

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)

extension Compositor {
    func renderPlain(_ b: CVPixelBuffer) -> CGImage { render(buffer: b, masks: [], covers: [])! }
}
