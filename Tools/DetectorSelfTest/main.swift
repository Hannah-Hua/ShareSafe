// Detector 的自動測試(不需要 Vision,1 秒內跑完)。在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/Detector.swift \
//     Tools/DetectorSelfTest/main.swift -o /tmp/detector_selftest && /tmp/detector_selftest
// 全部通過時結束碼為 0,任何一項失敗為 1。
//
// 用假的 TextLine:每個字元寬 10 px、行高 20 px,所以遮蔽框位置可以精確驗證。

import CoreGraphics
import Foundation

let charWidth: CGFloat = 10
let lineHeight: CGFloat = 20

func fakeLine(_ text: String, y: CGFloat = 100) -> TextLine {
    TextLine(text: text, rect: CGRect(x: 0, y: y, width: CGFloat(text.count) * charWidth, height: lineHeight)) { r in
        let lo = CGFloat(text.distance(from: text.startIndex, to: r.lowerBound))
        let hi = CGFloat(text.distance(from: text.startIndex, to: r.upperBound))
        return CGRect(x: lo * charWidth, y: y, width: (hi - lo) * charWidth, height: lineHeight)
    }
}

var failures = 0
func report(_ ok: Bool, _ name: String, _ detail: String) {
    if !ok { failures += 1 }
    print("\(ok ? "通過" : "失敗")  \(name):\(detail)")
}

// MARK: - normalizeDigits

let normCases: [(String, String)] = [
    ("O9l2-345-678", "0912-345-678"),
    ("０９１２３４５６７８", "0912345678"),
    ("0912一345一678", "0912-345-678"),
    ("0912ー345ー678", "0912-345-678"),
    ("0912−345−678", "0912-345-678"),
    ("〇九", "0九"),
    ("A1234S6789", "A123456789"),
    ("B0Z|G", "80216"),
    ("＋886　912", "+886 912"),
    ("hello world", "he110 w0r1d"),
]
for (input, want) in normCases {
    let got = Detector.normalizeDigits(input)
    report(got == want && got.count == input.count, "正規化「\(input)」", "預期「\(want)」,實際「\(got)」")
}

// 長度不變是整個 Detector 的前提:掃一遍所有會被換掉的字元
let allMapped = "OoＯｏ〇○ØølI|Ｉｌ丨ǀZＺSＳGＧBＢ－–—‐‑‒―−﹣─ー一＋\u{3000}"
report(Detector.normalizeDigits(allMapped).count == allMapped.count, "正規化長度不變", "\(allMapped.count) 字元")

// MARK: - maskBoxes

func kinds(_ boxes: [MaskBox]) -> [String] { boxes.map(\.kind.rawValue).sorted() }

/// 預期 text 裡的 `secret` 這一段會被遮,框位置要剛好是那段字 + padding,種類要包含 kind
func expectMasked(_ text: String, _ secret: String, _ kind: SensitiveKind, keywords: [String] = []) {
    let detector = Detector(keywords: keywords)
    let boxes = detector.maskBoxes(for: [fakeLine(text)])
    guard let r = text.range(of: secret) else { report(false, "遮「\(secret)」", "測試寫錯"); return }
    let lo = CGFloat(text.distance(from: text.startIndex, to: r.lowerBound))
    let want = CGRect(x: lo * charWidth, y: 100, width: CGFloat(secret.count) * charWidth, height: lineHeight)
        .insetBy(dx: -detector.padding, dy: -detector.padding)
    let covered = boxes.contains { $0.kind == kind && $0.rect.contains(want) }
    report(covered, "「\(text)」遮住「\(secret)」(\(kind.rawValue))", "實際 \(kinds(boxes))")
}

func expectNoMask(_ text: String, keywords: [String] = []) {
    let boxes = Detector(keywords: keywords).maskBoxes(for: [fakeLine(text)])
    report(boxes.isEmpty, "「\(text)」不該遮", "實際 \(kinds(boxes))")
}

expectMasked("Email: alice.chen@example.com 謝謝", "alice.chen@example.com", .email)
expectMasked("Mobile 0912-345-678", "0912-345-678", .phone)
expectMasked("Mobile 0912 345 678", "0912 345 678", .phone)
expectMasked("手機 O9l2-345-678", "O9l2-345-678", .phone)           // OCR 把 0 讀成 O、1 讀成 l
expectMasked("手機 0912一345一678", "0912一345一678", .phone)        // 中文 OCR 把 - 讀成「一」
expectMasked("手機 ０９１２３４５６７８", "０９１２３４５６７８", .phone)
expectMasked("Tel +886 912 345 678", "+886 912 345 678", .phone)
expectMasked("公司 02-27208889", "02-27208889", .phone)
expectMasked("公司 02-2720-8889", "02-2720-8889", .phone)          // 分段寫法沒有 7 位連續數字
expectMasked("公司 03-123-4567", "03-123-4567", .phone)
expectMasked("公司 (02)2720-8889", "(02)2720-8889", .phone)
expectMasked("公司 （０２）２７２０－８８８９", "（０２）２７２０－８８８９", .phone)
expectMasked("身分證 A123456789", "A123456789", .nationalID)
expectMasked("身分證 A1234S6789", "A1234S6789", .nationalID)       // OCR 把 5 讀成 S
expectMasked("身分證 S123456789", "S123456789", .longDigits)        // 開頭字母被正規化掉 → 由長數字接住
expectMasked("卡號 4111 1111 1111 1111", "4111 1111 1111 1111", .longDigits)   // 分段卡號:每段都不到 7 位
expectMasked("卡號 4111-1111-1111-1111", "4111-1111-1111-1111", .longDigits)
expectMasked("Amex 3782 822463 10005", "3782 822463 10005", .longDigits)
expectMasked("帳號 12345678901", "12345678901", .longDigits)
expectMasked("客戶 王小明 VIP", "王小明", .keyword, keywords: ["王小明"])
expectMasked("Project Falcon kickoff", "Falcon", .keyword, keywords: ["falcon"])

// 同一行出現兩次關鍵字,兩次都要遮
let twice = Detector(keywords: ["Falcon"]).maskBoxes(for: [fakeLine("Falcon vs falcon")])
report(twice.filter { $0.kind == .keyword }.count == 2, "關鍵字出現兩次", "實際 \(twice.count) 個框")

expectNoMask("Meeting at 10:30, room 3B")
expectNoMask("Hello World, see slide 12")
expectNoMask("Total 2024-11-30")
expectNoMask("建立日期 2026-01-01 價格 NT$ 99,999 版本 v4.0.9 完成度 100%")   // 產生器的誘餌欄位
expectNoMask("空白關鍵字不應遮任何東西", keywords: [""])

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)
