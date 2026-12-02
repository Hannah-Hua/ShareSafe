// Detector 的自動測試(不需要 Vision,1 秒內跑完)。在專案根目錄執行:
//   swiftc -O ShareSafe/Core/Models.swift ShareSafe/Pipeline/ExtensionDictionary.swift ShareSafe/Pipeline/Detector.swift \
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
// Vision 會在 @ 前後插空白
expectMasked("david.wang @example.org", "david.wang @example.org", .email)
expectMasked("zhihao.lee+work @example.net", "zhihao.lee+work @example.net", .email)
expectMasked("kwu69@ example.org", "kwu69@ example.org", .email)
// 被欄位或視窗邊緣切到的市話片段
expectMasked("@example.org", "@example.org", .email)
expectMasked("mple.co.uk", "mple.co.uk", .email)
expectMasked(".org", ".org", .email)
expectMasked("1 395 376", "1 395 376", .phone)
expectMasked("9-600", "9-600", .phone)
expectMasked("1395 376", "1395 376", .phone)
expectMasked("+880 941 395 316", "+880 941 395 316", .phone)
expectMasked("8 963", "8 963", .phone)
expectNoMask("v1.5.5")
expectNoMask("Project-Falcon")
expectNoMask("2026-02-17")
expectMasked("02-19655", "02-19655", .phone)
expectMasked("+886 950 533 1", "+886 950 533 1", .phone)
expectMasked("02-6572-0", "02-6572-0", .phone)
expectMasked("04-0640-1", "04-0640-1", .phone)
expectNoMask("建立日期 2026-11-21")
expectNoMask("版本 v1.5.5 完成度 78%")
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
// 12/2 終端機 dump 的實際 OCR 輸出:@ 讀成 C、市話開頭 0 讀成 9
expectMasked("login ok user=jason.lin+workCexample.com ip=10.0.3.4", "jason.lin+workCexample.com", .email)
expectMasked("login ok user=mliu45Cexample.net ip=10.0.6.156", "mliu45Cexample.net", .email)
// 第四輪 dump:@ 讀成 p/P
expectMasked("1ogin ok user=dchen9pexample.org ip=10.0.0.24", "dchen9pexample.org", .email)
expectMasked("1ogin ok user=shufen.changPexample.com ip=10.0.9.153", "shufen.changPexample.com", .email)
// 第四輪 dump:關鍵字 Helios-API 被讀成 Hel10S-API
expectMasked("deploy Hel10S-API v4.6.9 ok in 6.1s", "Hel10S-API", .keyword, keywords: ["Helios-API"])
expectMasked("[21:00:58] DEBUG contact 林志豪93-782-4896 北辰顧問有限公司", "93-782-4896", .phone)
expectMasked("[21:02:27] DEBUG contact 王佩珊 94-3699-5777 北辰顧問有限公司", "94-3699-5777", .phone)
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

// MARK: - 內建類型開關

/// 這行用 detector 偵測後,是否有框完整蓋住 secret 那段
func hits(_ detector: Detector, _ text: String, _ secret: String) -> Bool {
    guard let r = text.range(of: secret) else { return false }
    let lo = CGFloat(text.distance(from: text.startIndex, to: r.lowerBound))
    let want = CGRect(x: lo * charWidth, y: 100, width: CGFloat(secret.count) * charWidth, height: lineHeight)
    return detector.maskBoxes(for: [fakeLine(text)]).contains { $0.rect.contains(want) }
}

let noEmail = Detector(enabledKinds: Detector.builtInKinds.subtracting([.email]))
report(!hits(noEmail, "Email: alice@example.com", "alice@example.com"), "關掉 Email 就不遮 Email", "")
report(hits(noEmail, "Mobile 0912-345-678", "0912-345-678"), "關掉 Email 仍遮電話", "")
let nothing = Detector(enabledKinds: [])
report(nothing.maskBoxes(for: [fakeLine("A123456789 0912345678 a@b.com")]).isEmpty, "內建全關", "")
report(hits(Detector(keywords: ["Falcon"], enabledKinds: []), "Project Falcon", "Falcon"), "內建全關時自訂關鍵字仍有效", "")

// MARK: - 擴充字典

func dictCase(_ dict: ExtensionDictionary, masked: [(String, String)], clean: [String]) {
    let d = Detector(enabledKinds: [], dictionaries: [dict])
    for (text, secret) in masked {
        report(hits(d, text, secret), "\(dict.name):「\(text)」遮住「\(secret)」", "")
    }
    for text in clean {
        let boxes = d.maskBoxes(for: [fakeLine(text)])
        report(boxes.isEmpty, "\(dict.name):「\(text)」不該遮", "實際 \(boxes.count) 個框")
    }
}

dictCase(.profanity, masked: [
    ("幹!又當機了", "幹"), ("你這個機掰人", "機掰"), ("靠北喔", "靠北"), ("他媽的煩死了", "他媽的"),
    ("衝三小", "衝三小"), ("what the fuck is this", "fuck"), ("Fucking bug", "Fucking"),
    ("this is bullshit", "bullshit"), ("f*ck this", "f*ck"), ("oh sh!t", "sh!t"), ("WTF", "WTF"), ("傻逼", "傻逼"),
], clean: [
    "請各部門幹部準備報告", "他很能幹", "你在幹嘛", "幹細胞研究", "樹幹與主幹道",
    "我媽媽的生日", "他媽媽很好", "會議三小時", "class assistant", "Scunthorpe pass", "analysis of the cocktail",
])
dictCase(.sexual, masked: [
    ("約炮網站", "約炮"), ("A片下載", "A片"), ("free porn site", "porn"), ("nude photo", "nude"), ("Sex education", "Sex"),
], clean: ["analysis report", "Sussex office", "peacock", "document", "SMS 驗證碼", "保險公司"])
dictCase(.credentials, masked: [
    ("password: hunter2", "password: hunter2"), ("密碼:Abc12345", "密碼:Abc12345"), ("DB_PASSWORD=s3cr3t!", "PASSWORD=s3cr3t!"),
    ("key AKIAIOSFODNN7EXAMPLE", "AKIAIOSFODNN7EXAMPLE"),
    ("token ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789", "ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789"),
    ("Authorization: Bearer abcdefghijklmnop1234", "Bearer abcdefghijklmnop1234"),
    ("-----BEGIN RSA PRIVATE KEY-----", "-----BEGIN RSA PRIVATE KEY-----"),
], clean: ["請輸入密碼", "Forgot password?", "tokens used 1200", "commit 9f3a2b1"])
dictCase(.network, masked: [
    ("連線到 192.168.1.10 失敗", "192.168.1.10"), ("ip=10.0.3.254 login", "10.0.3.254"),
    ("請開 https://intranet.example.com/hr", "https://intranet.example.com/hr"), ("MAC 00:1A:2B:3C:4D:5E", "00:1A:2B:3C:4D:5E"),
], clean: ["版本 v4.0.9", "會議 10:30", "比分 3.5"])
dictCase(.money, masked: [
    ("報價 NT$ 99,999", "NT$ 99,999"), ("總計 $1,250.50", "$1,250.50"), ("預算 30萬元", "30萬元"), ("USD 500", "USD 500"),
], clean: ["第 3 季", "完成度 80%", "2026-11-30"])

// 使用者修改字典:刪掉「幹」、新增「爛透了」與字根「heck*」、新增例外詞「靠北邊走」
let edited = ExtensionDictionary.profanity.edited(
    entries: ExtensionDictionary.profanity.entries.filter { $0 != "幹" } + ["爛透了", "heck*", "  ", "*"],
    allow: ExtensionDictionary.profanity.allow + ["靠北邊走"])
let ed = Detector(enabledKinds: [], dictionaries: [edited])
report(!hits(ed, "幹!又當機了", "幹"), "字典修改:刪掉的詞不再遮", "")
report(hits(ed, "這版本爛透了", "爛透了"), "字典修改:新增的中文詞會遮", "")
report(hits(ed, "what the heckin bug", "heckin"), "字典修改:新增的英文字根會遮", "")
report(ed.maskBoxes(for: [fakeLine("請靠北邊走")]).isEmpty, "字典修改:新增的例外詞不遮", "")
report(hits(ed, "靠北喔", "靠北"), "字典修改:其他原有詞照常遮", "")
report(!edited.words.contains("") && !edited.prefixes.contains(""), "字典修改:空白與單獨 * 會被忽略", "")
report(ExtensionDictionary.profanity.entries.contains("fuck*"), "字典清單以 * 顯示英文字根", "")

// 字典預設不開:沒指定字典時,髒話不會被遮
report(Detector().maskBoxes(for: [fakeLine("靠北")]).isEmpty, "未開字典不遮髒話", "")

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)
