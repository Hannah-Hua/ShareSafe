// 產生 ShareSafe 的 App 圖示(1024×1024 PNG),再由 make_icons.sh 縮成各尺寸。在專案根目錄執行:
//   swiftc Tools/AppIcon/main.swift -o /tmp/appicon && /tmp/appicon icon_1024.png
//
// 設計:macOS 圓角方形底(藍→靛漸層)+ 白色盾牌;盾牌裡是三行「文字」,中間那行有一段被霧面遮住,
// 代表「分享時把敏感資料遮掉」。

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// 用左上角原點畫,比較好想
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ colors: [CGColor], _ locs: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locs)!
}

// MARK: 底:Apple 圖示格線(824×824、留 100 邊)、連續曲率圓角
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.30))
ctx.addPath(bodyPath); ctx.setFillColor(rgb(0x2B4BD8)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x38B6FF), rgb(0x3A6BF0), rgb(0x4A2FC8)], [0, 0.5, 1]),
                       start: CGPoint(x: 200, y: 100), end: CGPoint(x: 820, y: 924), options: [])
// 左上柔光
ctx.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)], [0, 1]),
                       startCenter: CGPoint(x: 280, y: 200), startRadius: 0,
                       endCenter: CGPoint(x: 280, y: 200), endRadius: 560, options: [])
ctx.restoreGState()

// 細的內框高光
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(rgb(0xFFFFFF, 0.22)); ctx.setLineWidth(3); ctx.strokePath()
ctx.restoreGState()

// MARK: 盾牌
func shieldPath(in r: CGRect) -> CGPath {
    let p = CGMutablePath()
    let top = r.minY, mid = r.midX, w = r.width, h = r.height
    let shoulder = top + h * 0.10
    p.move(to: CGPoint(x: mid, y: top))
    // 上緣:中間略高,往兩側肩膀
    p.addCurve(to: CGPoint(x: r.maxX, y: shoulder),
               control1: CGPoint(x: mid + w * 0.18, y: top + h * 0.06),
               control2: CGPoint(x: r.maxX - w * 0.10, y: shoulder - h * 0.02))
    // 右側往下收到尖端
    p.addCurve(to: CGPoint(x: mid, y: r.maxY),
               control1: CGPoint(x: r.maxX + w * 0.01, y: top + h * 0.62),
               control2: CGPoint(x: mid + w * 0.30, y: r.maxY - h * 0.08))
    p.addCurve(to: CGPoint(x: r.minX, y: shoulder),
               control1: CGPoint(x: mid - w * 0.30, y: r.maxY - h * 0.08),
               control2: CGPoint(x: r.minX - w * 0.01, y: top + h * 0.62))
    p.addCurve(to: CGPoint(x: mid, y: top),
               control1: CGPoint(x: r.minX + w * 0.10, y: shoulder - h * 0.02),
               control2: CGPoint(x: mid - w * 0.18, y: top + h * 0.06))
    p.closeSubpath()
    return p
}

let shieldRect = CGRect(x: 262, y: 222, width: 500, height: 600)
let shield = shieldPath(in: shieldRect)

ctx.saveGState()
// 座標上下翻轉過,陰影 offset 的 y 也要反過來:負值 = 往下
ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 36, color: rgb(0x10155A, 0.40))
ctx.addPath(shield); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shield); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xFFFFFF), rgb(0xE4ECFF)], [0, 1]),
                       start: CGPoint(x: 0, y: shieldRect.minY), end: CGPoint(x: 0, y: shieldRect.maxY), options: [])
ctx.restoreGState()

// MARK: 盾牌裡的三行字,中間一段被霧面遮住
func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor) {
    ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
    ctx.setFillColor(color); ctx.fillPath()
}
let ink = rgb(0x2A3F9E)
let lineH: CGFloat = 46
bar(372, 348, 280, lineH, ink)                         // 第一行
bar(372, 436, 70, lineH, ink)                          // 第二行開頭的字
// 第二行被遮住的那段:霧面藍膠囊 + 高光,像一塊磨砂玻璃
let maskRect = CGRect(x: 458, y: 424, width: 206, height: 70)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: rgb(0x3A6BF0, 0.35))
ctx.addPath(CGPath(roundedRect: maskRect, cornerWidth: 35, cornerHeight: 35, transform: nil))
ctx.setFillColor(rgb(0x38B6FF)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: maskRect, cornerWidth: 35, cornerHeight: 35, transform: nil)); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x6FD0FF), rgb(0x3A7BF5)], [0, 1]),
                       start: CGPoint(x: 0, y: maskRect.minY), end: CGPoint(x: 0, y: maskRect.maxY), options: [])
// 斜向的磨砂條紋
ctx.setStrokeColor(rgb(0xFFFFFF, 0.22)); ctx.setLineWidth(10)
var sx = maskRect.minX - 80
while sx < maskRect.maxX + 80 {
    ctx.move(to: CGPoint(x: sx, y: maskRect.maxY)); ctx.addLine(to: CGPoint(x: sx + 70, y: maskRect.minY))
    sx += 34
}
ctx.strokePath()
ctx.restoreGState()
bar(372, 524, 200, lineH, ink)                         // 第三行
// 盾牌下方的勾:代表「已驗證、安全」
ctx.saveGState()
ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(42)
ctx.setStrokeColor(rgb(0x22C08A))
ctx.move(to: CGPoint(x: 456, y: 664)); ctx.addLine(to: CGPoint(x: 500, y: 706)); ctx.addLine(to: CGPoint(x: 578, y: 630))
ctx.strokePath()
ctx.restoreGState()

let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png")
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print(url.path)
