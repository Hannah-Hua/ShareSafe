// 畫 ShareSafe 的 App 圖示(1024×1024 PNG),由 make_icons.sh 縮成各尺寸。用法:appicon <輸出.png>
//
// 造型沿用原設計(螢幕 + 鎖頭),風格比照 Apple 自家 App 圖示:
//   • 滿版彩色的連續曲率圓角方形(superellipse),上亮下深的漸層、頂部柔光
//   • 鋁合金銀色螢幕(像 iMac:玻璃面板 + 下巴 + 斜面底座),光從正上方來
//   • 螢幕上一個白色鎖頭,帶柔和陰影與高光
// 座標用左上角原點(下面先把畫布上下翻轉),陰影的 y offset 因此要用負值才是往下。

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let S: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ stops: [(UInt32, CGFloat)], alpha: CGFloat = 1) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { rgb($0.0, alpha) } as CFArray, locations: stops.map(\.1))!
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
/// 在 path 裡填垂直漸層
func fillVertical(_ path: CGPath, _ g: CGGradient, from y0: CGFloat, to y1: CGFloat) {
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}
func shadow(_ path: CGPath, dy: CGFloat, blur: CGFloat, _ color: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -dy), blur: blur, color: color)
    ctx.addPath(path); ctx.setFillColor(rgb(0x000000)); ctx.fillPath()
    ctx.restoreGState()
}

/// Apple 圖示的連續曲率圓角(superellipse,n≈5)
func squircle(_ r: CGRect, n: CGFloat = 5) -> CGPath {
    let p = CGMutablePath()
    let a = r.width / 2, b = r.height / 2, cx = r.midX, cy = r.midY
    for i in 0...720 {
        let t = CGFloat(i) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath()
    return p
}

// MARK: - 底:滿版藍色圓角方形

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = squircle(body)
shadow(bodyPath, dy: 12, blur: 30, rgb(0x000000, 0.30))
fillVertical(bodyPath, gradient([(0x8FD8FF, 0), (0x3D9BF5, 0.55), (0x2463D9, 1)]), from: body.minY, to: body.maxY)
ctx.saveGState(); ctx.addPath(bodyPath); ctx.clip()
// 頂部柔光
ctx.drawRadialGradient(CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!,
                       startCenter: CGPoint(x: 512, y: 60), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 60), endRadius: 620, options: [])
ctx.restoreGState()

// MARK: - 螢幕底座(先畫,螢幕會蓋住它的上緣)

let neck = CGMutablePath()
neck.move(to: CGPoint(x: 452, y: 660)); neck.addLine(to: CGPoint(x: 572, y: 660))
neck.addLine(to: CGPoint(x: 596, y: 772)); neck.addLine(to: CGPoint(x: 428, y: 772)); neck.closeSubpath()
fillVertical(neck, gradient([(0x9AA6B6, 0), (0xC9D2DD, 0.55), (0xE7ECF2, 1)]), from: 660, to: 772)

let foot = rounded(CGRect(x: 372, y: 764, width: 280, height: 26), 13)
shadow(foot, dy: 10, blur: 22, rgb(0x0B2A6B, 0.45))
fillVertical(foot, gradient([(0xF4F7FA, 0), (0xB8C2CE, 1)]), from: 764, to: 790)

// MARK: - 螢幕本體:銀色機身 + 玻璃面板 + 下巴

let frame = CGRect(x: 198, y: 232, width: 628, height: 452)
let framePath = rounded(frame, 40)
shadow(framePath, dy: 22, blur: 44, rgb(0x0B2A6B, 0.45))
fillVertical(framePath, gradient([(0xFBFCFE, 0), (0xE3E8EF, 0.7), (0xC7CFDA, 1)]), from: frame.minY, to: frame.maxY)
// 機身上緣的亮線
ctx.saveGState(); ctx.addPath(framePath); ctx.clip()
ctx.addPath(rounded(frame.insetBy(dx: 1.5, dy: 1.5), 39)); ctx.setStrokeColor(rgb(0xFFFFFF, 0.9)); ctx.setLineWidth(3); ctx.strokePath()
ctx.restoreGState()

// 黑色細邊框 + 螢幕
let glass = CGRect(x: 218, y: 252, width: 588, height: 352)
ctx.addPath(rounded(glass, 24)); ctx.setFillColor(rgb(0x0E1628)); ctx.fillPath()
let screen = glass.insetBy(dx: 12, dy: 12)
let screenPath = rounded(screen, 14)
ctx.saveGState(); ctx.addPath(screenPath); ctx.clip()
ctx.drawLinearGradient(gradient([(0x2FB4FF, 0), (0x2C6BF2, 0.5), (0x5B3FD9, 1)]),
                       start: CGPoint(x: screen.minX, y: screen.minY), end: CGPoint(x: screen.maxX, y: screen.maxY), options: [])
// 鎖頭後面的光暈
ctx.drawRadialGradient(CGGradient(colorsSpace: space, colors: [rgb(0xBFE6FF, 0.55), rgb(0xBFE6FF, 0)] as CFArray, locations: [0, 1])!,
                       startCenter: CGPoint(x: 512, y: 430), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 430), endRadius: 230, options: [])
// 玻璃的斜向反光
let glare = CGMutablePath()
glare.move(to: CGPoint(x: screen.minX, y: screen.minY))
glare.addLine(to: CGPoint(x: screen.minX + 300, y: screen.minY))
glare.addLine(to: CGPoint(x: screen.minX + 120, y: screen.maxY))
glare.addLine(to: CGPoint(x: screen.minX, y: screen.maxY)); glare.closeSubpath()
ctx.addPath(glare); ctx.setFillColor(rgb(0xFFFFFF, 0.07)); ctx.fillPath()
ctx.restoreGState()

// 下巴上的一條細分隔線
ctx.addPath(rounded(CGRect(x: frame.minX + 2, y: 616, width: frame.width - 4, height: 2), 1))
ctx.setFillColor(rgb(0xFFFFFF, 0.6)); ctx.fillPath()

// MARK: - 鎖頭

let lockBody = CGRect(x: 424, y: 402, width: 176, height: 136)
let lockPath = rounded(lockBody, 30)

// 鎖環(在鎖身後面)
let shackle = CGMutablePath()
shackle.move(to: CGPoint(x: 464, y: 410))
shackle.addLine(to: CGPoint(x: 464, y: 370))
shackle.addArc(center: CGPoint(x: 512, y: 370), radius: 48, startAngle: .pi, endAngle: 0, clockwise: false)
shackle.addLine(to: CGPoint(x: 560, y: 410))
let shackleStroke = shackle.copy(strokingWithWidth: 28, lineCap: .butt, lineJoin: .round, miterLimit: 10)
shadow(shackleStroke, dy: 8, blur: 16, rgb(0x0A1F5C, 0.35))
fillVertical(shackleStroke, gradient([(0xFFFFFF, 0), (0xD9E4F5, 1)]), from: 322, to: 410)

shadow(lockPath, dy: 14, blur: 26, rgb(0x0A1F5C, 0.45))
fillVertical(lockPath, gradient([(0xFFFFFF, 0), (0xE8EEF8, 0.6), (0xCFDBEE, 1)]), from: lockBody.minY, to: lockBody.maxY)
// 鎖身上緣高光
ctx.saveGState(); ctx.addPath(lockPath); ctx.clip()
ctx.addPath(rounded(CGRect(x: lockBody.minX + 10, y: lockBody.minY + 6, width: lockBody.width - 20, height: 3), 1.5))
ctx.setFillColor(rgb(0xFFFFFF, 0.9)); ctx.fillPath()
ctx.restoreGState()

// 鑰匙孔
let keyhole = CGMutablePath()
keyhole.addEllipse(in: CGRect(x: 494, y: 444, width: 36, height: 36))
keyhole.addPath(rounded(CGRect(x: 503, y: 466, width: 18, height: 42), 9))
fillVertical(keyhole, gradient([(0x2A4FB8, 0), (0x3B6FE0, 1)]), from: 444, to: 508)

let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png")
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
