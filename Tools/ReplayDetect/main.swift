// 離線重放:把已存成 PNG 的畫面(例如錄影中沒遮蔽的來源視窗)丟進 App 自己的 OCRService + Detector,
// 印出每一行讀到什麼、有沒有被遮。用來查「App 讀成什麼」,和 leak_checker 的獨立 OCR 對照。
// 編譯並執行(專案根目錄):
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/Detector.swift ShareSafe/Pipeline/ExtensionDictionary.swift \
//     ShareSafe/Pipeline/OCRService.swift ShareSafe/Pipeline/MaskRefiner.swift Tools/ReplayDetect/main.swift -o /tmp/replay && /tmp/replay "關鍵字1,關鍵字2" a.png b.png ...
// 環境變數 REPLAY_OUT=資料夾:另存畫上遮蔽框的 PNG(紅=原始框、藍=精修後)。
// 環境變數 REPLAY_LIST=1:每一行都印「LINE<TAB>檔名<TAB>自己的框數<TAB>文字」,用來比較兩版 Detector。
// 環境變數 REPLAY_SHOW=字串:另外印出所有含該字串的行(及是否被遮)。
// 只印「含 @ 或長數字、卻沒被遮蔽框碰到」的行(= App 會漏遮的候選),最後印統計。

import AppKit
import CoreVideo
import Foundation

func buffer(from path: String) -> CVPixelBuffer? {
    guard let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, cg.width, cg.height, kCVPixelFormatType_32BGRA, nil, &pb)
    guard let b = pb else { return nil }
    CVPixelBufferLockBaseAddress(b, [])
    defer { CVPixelBufferUnlockBaseAddress(b, []) }
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(b), width: cg.width, height: cg.height, bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return b
}

/// 畫出遮蔽框:紅 = Detector 的原始框,藍 = MaskRefiner 精修後(Compositor 實際蓋的)
func annotate(_ b: CVPixelBuffer, raw: [CGRect], refined: [CGRect], to path: String) {
    CVPixelBufferLockBaseAddress(b, [])
    defer { CVPixelBufferUnlockBaseAddress(b, []) }
    let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
    guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return }
    func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: CGFloat(h) - r.maxY, width: r.width, height: r.height) }
    ctx.setLineWidth(2)
    ctx.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); for r in raw { ctx.stroke(flip(r)) }
    ctx.setStrokeColor(CGColor(red: 0, green: 0.3, blue: 1, alpha: 1)); for r in refined { ctx.stroke(flip(r)) }
    guard let img = ctx.makeImage() else { return }
    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { print("用法: replay \"kw1,kw2\" a.png b.png ..."); exit(2) }
let keywords = args[0].split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
let ocr = OCRService()
let detector = Detector(keywords: keywords)
var frames = 0, framesWithMiss = 0
for path in args.dropFirst() {
    guard let buf = buffer(from: path) else { print("讀不到 \(path)"); continue }
    frames += 1
    let lines = try await ocr.recognize(buf, roi: nil)
    let masks = detector.maskBoxes(for: lines).map(\.rect)
    func ownMasked(_ r: CGRect) -> Bool { masks.contains { $0.intersects(r) && $0.midY >= r.minY && $0.midY <= r.maxY } }
    var missed: [String] = []
    for l in lines {
        let digits = l.text.filter(\.isNumber).count
        let looks = l.text.contains("@") || l.text.contains("+88") || digits >= 8
        if looks && !ownMasked(l.rect) { missed.append(l.text) }
    }
    if !missed.isEmpty { framesWithMiss += 1 }
    if let outDir = ProcessInfo.processInfo.environment["REPLAY_OUT"] {
        annotate(buf, raw: masks, refined: masks.map { MaskRefiner.refine($0, in: buf) },
                 to: outDir + "/" + (path as NSString).lastPathComponent)
    }
    if ProcessInfo.processInfo.environment["REPLAY_LIST"] != nil {
        for l in lines {
            let n = masks.filter { $0.intersects(l.rect) && $0.midY >= l.rect.minY && $0.midY <= l.rect.maxY }.count
            print("LINE\t\((path as NSString).lastPathComponent)\t\(n)\t\(l.text)")
        }
    }
    if let show = ProcessInfo.processInfo.environment["REPLAY_SHOW"] {
        for l in lines where l.text.localizedCaseInsensitiveContains(show) {
            print("    · \(ownMasked(l.rect) ? "已遮" : "未遮") \(l.text)")
        }
    }
    print("\((path as NSString).lastPathComponent): 行 \(lines.count) 遮蔽框 \(masks.count) 疑似漏遮 \(missed.count)")
    for m in missed { print("    ✗ \(m)") }
}
print("共 \(frames) 張,其中 \(framesWithMiss) 張有疑似漏遮的行")
