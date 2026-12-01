// OCRService 的合成圖自動測試(需要真的跑 Vision,約 10 秒)。在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/OCRService.swift \
//     Tools/OCRServiceSelfTest/main.swift -o /tmp/ocr_selftest && /tmp/ocr_selftest
// 全部通過時結束碼為 0,任何一項失敗為 1。
//
// 做法:在已知的像素位置(左上角原點)畫字 → 丟給 OCRService → 檢查回傳的框有沒有落在原位。
// 涵蓋:整幀、帶 ROI(驗證「boundingBox 相對於 ROI」的假設)、行內 subrect、.fast 與繁中。

import AppKit
import CoreText
import CoreVideo
import Foundation
import Vision

let width = 1600
let height = 1000

struct Placed {
    let text: String
    /// 文字外框(像素、左上角原點),由 CoreText 量測得出
    let rect: CGRect
}

/// 白底黑字的 BGRA buffer;每個 item 是 (文字, 左上角 x, 左上角 y, 字級)
func render(_ items: [(String, CGFloat, CGFloat, CGFloat)]) -> (CVPixelBuffer, [Placed]) {
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &out)
    let buffer = out!
    CVPixelBufferLockBaseAddress(buffer, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    var placed: [Placed] = []
    for (text, x, top, size) in items {
        let font = CTFontCreateWithName("PingFang TC" as CFString, size, nil)
        let attr = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: CGColor(gray: 0, alpha: 1)])
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        // CGContext 是左下角原點:基線 y = height - (top + ascent)
        ctx.textPosition = CGPoint(x: x, y: CGFloat(height) - top - ascent)
        CTLineDraw(line, ctx)
        placed.append(Placed(text: text, rect: CGRect(x: x, y: top, width: w, height: ascent + descent)))
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return (buffer, placed)
}

func run(_ ocr: OCRService, _ buffer: CVPixelBuffer, roi: CGRect?) -> Result<[TextLine], Error> {
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: Result<[TextLine], Error> = .success([])
    Task {
        do { result = .success(try await ocr.recognize(buffer, roi: roi)) }
        catch { result = .failure(error) }
        sem.signal()
    }
    sem.wait()
    return result
}

/// 兩個框的 IoU(交集 / 聯集)
func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let i = a.intersection(b)
    if i.isNull { return 0 }
    let inter = i.width * i.height
    return inter / (a.width * a.height + b.width * b.height - inter)
}

func compact(_ s: String) -> String { s.filter { !$0.isWhitespace } }

func fmt(_ r: CGRect) -> String {
    String(format: "(%.0f, %.0f, %.0f×%.0f)", r.minX, r.minY, r.width, r.height)
}

var failures = 0
func report(_ ok: Bool, _ name: String, _ detail: String) {
    if !ok { failures += 1 }
    print("\(ok ? "通過" : "失敗")  \(name):\(detail)")
}

/// 在 lines 裡找文字相符的那行,檢查框和預期位置的 IoU
func expectLine(_ name: String, _ lines: [TextLine], _ want: Placed, minIoU: CGFloat = 0.5) {
    guard let line = lines.first(where: { compact($0.text) == compact(want.text) }) else {
        report(false, name, "找不到「\(want.text)」,實際辨識到 \(lines.map(\.text))")
        return
    }
    let v = iou(line.rect, want.rect)
    report(v >= minIoU, name, "預期 \(fmt(want.rect)),實際 \(fmt(line.rect)),IoU \(String(format: "%.2f", v))")
}

let email = "Contact: alice.chen@example.com"
let (buffer, placed) = render([
    (email, 120, 140, 40),
    ("Order 0912-345-678", 900, 140, 40),
    ("ACCOUNT 12345678", 200, 620, 44),
    ("Invoice total 4096", 820, 820, 36),
])
let accurate = OCRService()

// 1. 整幀:四行都要在原位
if case .success(let lines) = run(accurate, buffer, roi: nil) {
    for p in placed { expectLine("整幀「\(p.text)」", lines, p) }
} else { report(false, "整幀", "OCR 丟出錯誤") }

// 2. ROI 只框下半部、而且不從 x=0 開始:回傳框仍要是「整幀」像素座標
let roi = CGRect(x: 150, y: 560, width: 1400, height: 400)
if case .success(let lines) = run(accurate, buffer, roi: roi) {
    expectLine("ROI「\(placed[2].text)」", lines, placed[2])
    expectLine("ROI「\(placed[3].text)」", lines, placed[3])
    let outside = lines.filter { !roi.insetBy(dx: -8, dy: -8).contains($0.rect) }
    report(outside.isEmpty, "ROI 外不應有結果", outside.isEmpty ? "無" : outside.map { "\($0.text) \(fmt($0.rect))" }.joined(separator: ", "))
} else { report(false, "ROI", "OCR 丟出錯誤") }

// 3. ROI 完全在畫面外 → 空陣列
if case .success(let lines) = run(accurate, buffer, roi: CGRect(x: 5000, y: 5000, width: 10, height: 10)) {
    report(lines.isEmpty, "ROI 在畫面外", "回傳 \(lines.count) 行")
}

// 4. subrect:email 那段的框要落在整行框裡,而且在「Contact:」右邊
if case .success(let lines) = run(accurate, buffer, roi: nil),
   let line = lines.first(where: { $0.text.contains("@") }),
   let r = line.text.range(of: "alice.chen@example.com") {
    let sub = line.subrect(r)
    let prefixWidth = placed[0].rect.width * CGFloat("Contact: ".count) / CGFloat(email.count)
    let ok = line.rect.insetBy(dx: -2, dy: -2).contains(sub) && sub.minX > placed[0].rect.minX + prefixWidth * 0.6
    report(ok, "行內 subrect", "整行 \(fmt(line.rect)),email 段 \(fmt(sub))")
} else { report(false, "行內 subrect", "找不到 email 那行") }

// 5. 繁中:accurate 要讀得出中文;fast 只支援拉丁語系,記錄它的實際行為(不算失敗)
let zh = "客戶姓名 王小明 電話 0912345678"
let (zhBuffer, zhPlaced) = render([(zh, 100, 300, 44)])
if case .success(let lines) = run(accurate, zhBuffer, roi: nil) {
    expectLine("accurate + zh-Hant 讀中文", lines, zhPlaced[0])
}
let fastZh = OCRService()
fastZh.recognitionLevel = .fast
print("      .fast 支援語言:\(OCRService.supportedLanguages(for: .fast))")
print("      .fast 實際使用語言(設定 zh-Hant,en-US):\(fastZh.effectiveLanguages)")
switch run(fastZh, zhBuffer, roi: nil) {
case .success(let lines):
    let text = lines.map(\.text).joined(separator: " ")
    report(text.contains("0912345678"), ".fast 讀數字(中文會讀錯,這是預期)", "辨識結果「\(text)」")
case .failure(let e):
    report(false, ".fast 讀數字", "丟出錯誤 \(e)")
}

// 6. 耗時:同一張整幀,fast vs accurate
func avgMs(_ ocr: OCRService, _ b: CVPixelBuffer, runs: Int = 5) -> Double {
    _ = run(ocr, b, roi: nil)                    // 暖機
    let t0 = Date()
    for _ in 0..<runs { _ = run(ocr, b, roi: nil) }
    return Date().timeIntervalSince(t0) * 1000 / Double(runs)
}
let fast = OCRService(); fast.recognitionLevel = .fast
print(String(format: "\n%dx%d 整幀平均:accurate %.0f ms,fast %.0f ms", width, height,
             avgMs(accurate, buffer), avgMs(fast, buffer)))

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)
