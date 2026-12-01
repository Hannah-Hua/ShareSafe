// 把設計好的圖(Tools/AppIcon/source.png,1024×1024 白底)放進 macOS 標準圓角方形,輸出 1024×1024 PNG。
// 由 make_icons.sh 呼叫,再縮成各尺寸。用法:appicon <source.png> <輸出.png>
//
// macOS 圖示格線:畫布 1024、圖示本體 824×824(四邊留 100)、圓角約 185,外加一點陰影。
// 原圖下方有「SHARESAFE」字樣:圖示只要圖,所以從 textTop 往下淡出成白色,再以螢幕為中心裁成正方形。
// 座標以 1024×1024 原圖、左上角原點為準(實測:螢幕連底座到 y≈656,字的光暈從 y≈658 開始)。

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3,
      let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let source = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
    print("用法:appicon <source.png> <輸出.png>"); exit(1)
}

let S: CGFloat = 1024
let textTop: CGFloat = 634        // 從這裡開始淡出(底座陰影跟著自然淡掉)
let fade: CGFloat = 23            // 淡出的高度:到 y=657 全白,字的光暈(658 起)完全不會露出
let cropRect1024 = CGRect(x: 192, y: 135, width: 640, height: 640)   // 以螢幕(x 261–763、y 250–656)為中心

/// 把字擦掉後的原圖
func withoutText(_ img: CGImage) -> CGImage {
    let w = img.width, h = img.height
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let k = CGFloat(h) / 1024
    let white = CGColor(gray: 1, alpha: 1), clear = CGColor(gray: 1, alpha: 0)
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [clear, white] as CFArray, locations: [0, 1])!
    // CoreGraphics 是左下角原點:原圖的 y 要換成 h - y
    let yStart = CGFloat(h) - textTop * k, yEnd = CGFloat(h) - (textTop + fade) * k
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: yStart), end: CGPoint(x: 0, y: yEnd), options: [])
    c.setFillColor(white)
    c.fill(CGRect(x: 0, y: 0, width: CGFloat(w), height: yEnd))
    return c.makeImage()!
}
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// 陰影(CoreGraphics 原點在左下,負 y = 往下)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.28))
ctx.addPath(path); ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillPath()
ctx.restoreGState()

// 原圖中間範圍畫進圓角方形
let k = CGFloat(source.width) / 1024
let cropRect = CGRect(x: cropRect1024.minX * k, y: cropRect1024.minY * k,
                      width: cropRect1024.width * k, height: cropRect1024.height * k).integral   // cropping 用左上角原點
ctx.saveGState()
ctx.addPath(path); ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(withoutText(source).cropping(to: cropRect)!, in: body)
ctx.restoreGState()

// 淡淡的外框,白底圖示放在白色背景上時才看得出邊界
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1, dy: 1), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.08)); ctx.setLineWidth(2); ctx.strokePath()

let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
