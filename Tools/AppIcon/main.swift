// 把設計好的圖(Tools/AppIcon/source.png,1024×1024 白底)放進 macOS 標準圓角方形,輸出 1024×1024 PNG。
// 由 make_icons.sh 呼叫,再縮成各尺寸。用法:appicon <source.png> <輸出.png>
//
// macOS 圖示格線:畫布 1024、圖示本體 824×824(四邊留 100)、圓角約 185,外加一點陰影。
// 原圖四周留白較多,先裁掉外圈(只取中間 crop 的範圍)讓主體在小尺寸也夠大。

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
let crop: CGFloat = 0.74          // 取原圖中間 74% 的範圍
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
let w = CGFloat(source.width), h = CGFloat(source.height)
let cropRect = CGRect(x: w * (1 - crop) / 2, y: h * (1 - crop) / 2, width: w * crop, height: h * crop).integral
ctx.saveGState()
ctx.addPath(path); ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(source.cropping(to: cropRect)!, in: body)
ctx.restoreGState()

// 淡淡的外框,白底圖示放在白色背景上時才看得出邊界
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1, dy: 1), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.08)); ctx.setLineWidth(2); ctx.strokePath()

let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
