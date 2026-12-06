import CoreGraphics
import Foundation

/// 【負責人 B】敏感資料偵測:正規式 + 關鍵字。原則:寧可多遮,不要漏遮。
struct Detector: Detecting {

    var keywords: [String] = []
    /// 要偵測的內建類型(設定頁的開關);預設全開
    var enabledKinds: Set<SensitiveKind> = Self.builtInKinds
    /// 遮蔽框外擴的像素,避免字邊緣露出
    var padding: CGFloat = 3

    /// 設定頁可以開關的內建類型
    static let builtInKinds: Set<SensitiveKind> = [.email, .phone, .nationalID, .longDigits]

    private var dictionaryMatchers: [ExtensionDictionary.Matcher] = []

    init(keywords: [String] = [], enabledKinds: Set<SensitiveKind> = Self.builtInKinds,
         dictionaries: [ExtensionDictionary] = []) {
        self.keywords = keywords
        self.enabledKinds = enabledKinds
        self.dictionaryMatchers = dictionaries.map(ExtensionDictionary.Matcher.init)
    }

    private struct Rule {
        let kind: SensitiveKind
        let regex: NSRegularExpression
        /// true:在「數字正規化」後的字串比對(O→0、l→1、全形→半形),用來容忍 OCR 誤判
        let useDigitNormalized: Bool
    }

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }

    private static let rules: [Rule] = [
        // Vision 常在 @ 前後插入空白("david.wang @example.org"),所以 @ 兩側容許一個空白
        Rule(kind: .email, regex: rx(#"[\w.+-]+\s?@\s?[\w-]+(?:\.[\w-]+)+"#), useDigitNormalized: false),
        // 欄位被視窗左緣切掉前半段後只剩尾巴:"@example.org"、"mple.co.uk"、".org"
        Rule(kind: .email, regex: rx(#"@\s?[\w-]+(?:\.[\w-]+)+"#), useDigitNormalized: false),
        Rule(kind: .email, regex: rx(#"^[\w-]{0,10}\.(?:co\.uk|uk|com|org|net)$"#), useDigitNormalized: false),
        // 12/2 終端機 dump:小字的 @ 被讀成 C("jason.lin+workCexample.com"、"mliu45Cexample.net"),上面的規則接不住。
        // 小寫字母或數字後接 C/G/Q/P、再接網域與常見後綴 → 當成 Email 遮(寧可多遮到 SoftCorp.com 這類網域)
        Rule(kind: .email, regex: rx(#"[\w.+-]*[a-z0-9][CGQP][a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|net|org|edu|gov|io|tw|co\.uk|uk)\b"#), useDigitNormalized: false),
        // 第四輪 dump:"dchen9pexample.org"、"shufen.changPexample.com"(@ 讀成 p/P/9)。已知的信箱網域前面接任何一個
        // 像 @ 的字元也遮(不含一般小寫 c/g/q,否則每個含這些字母的網域都會中)
        Rule(kind: .email, regex: rx(#"[\w.+-]+[cCgGqQpP9](?:gmail|yahoo|hotmail|outlook|icloud|example)\.[a-z]{2,}(?:\.[a-z]{2})?\b"#), useDigitNormalized: false),
        Rule(kind: .phone, regex: rx(#"(?<!\d)09\d{2}[-\s]?\d{3}[-\s]?\d{3}(?!\d)"#), useDigitNormalized: true),
        Rule(kind: .phone, regex: rx(#"\+88[0-9][-\s]?9\d{2}[-\s]?\d{3}[-\s]?\d{3}"#), useDigitNormalized: true),
        // 被切到一半的手機(+886 950 533 1)
        Rule(kind: .phone, regex: rx(#"\+88[0-9][-\s]?9\d{2}(?:[-\s]?\d{1,3}){1,2}"#), useDigitNormalized: true),
        // 欄位被視窗左緣切掉前半段後,只剩尾巴的整行文字(1 395 376、9-600、8 963)
        Rule(kind: .phone, regex: rx(#"^\d{1,4}[-\s]\d{3}(?:[-\s]\d{3})?$"#), useDigitNormalized: true),
        Rule(kind: .phone, regex: rx(#"(?<!\d)0\d{1,2}[-\s]\d{6,8}(?!\d)"#), useDigitNormalized: true),
        // 市話分段(02-2720-8889、03-123-4567)與括號區碼((02)2720-8889)
        Rule(kind: .phone, regex: rx(#"(?<!\d)0\d{1,2}[-\s]\d{3,4}[-\s]\d{4}(?!\d)"#), useDigitNormalized: true),
        // 被視窗邊緣或欄位切到的市話片段(02-19655、02-6572-0、04-0640-1):露出來的數字一樣是個資
        Rule(kind: .phone, regex: rx(#"(?<!\d)0\d{1,2}-\d{3,5}(?:-\d{0,3})?(?!\d)"#), useDigitNormalized: true),
        Rule(kind: .phone, regex: rx(#"[(（]0\d{1,2}[)）]\s?\d{3,4}[-\s]?\d{4}(?!\d)"#), useDigitNormalized: true),
        // 12/2 終端機 dump:市話開頭的 0 被讀成 9("03-782-4896" → "93-782-4896"、"94-3699-5777"),整串漏遮
        Rule(kind: .phone, regex: rx(#"(?<!\d)9\d[-\s]\d{3,4}[-\s]\d{4}(?!\d)"#), useDigitNormalized: true),
        // 正規化只把字母變數字:開頭字母若被換掉(O/I/S/B/Z/G),整串變 10 位數字,由 longDigits 接住
        Rule(kind: .nationalID, regex: rx(#"(?<![A-Za-z])[A-Z][12]\d{8}(?!\d)"#), useDigitNormalized: true),
        // 信用卡號分段寫時每段都不到 7 位,長數字規則接不住:4-4-4-(1~7) 與 Amex 4-6-5
        Rule(kind: .longDigits, regex: rx(#"(?<!\d)\d{4}[-\s]\d{4}[-\s]\d{4}[-\s]\d{1,7}(?!\d)"#), useDigitNormalized: true),
        Rule(kind: .longDigits, regex: rx(#"(?<!\d)\d{4}[-\s]\d{6}[-\s]\d{5}(?!\d)"#), useDigitNormalized: true),
        // 保守兜底:連續 7 位以上數字一律遮
        Rule(kind: .longDigits, regex: rx(#"\d{7,}"#), useDigitNormalized: true),
    ]

    func maskBoxes(for lines: [TextLine]) -> [MaskBox] {
        var out: [MaskBox] = []
        for line in lines {
            let text = line.text
            let digitNorm = Self.normalizeDigits(text)

            for rule in Self.rules where enabledKinds.contains(rule.kind) {
                let target = rule.useDigitNormalized ? digitNorm : text
                let whole = NSRange(target.startIndex..., in: target)
                for m in rule.regex.matches(in: target, range: whole) {
                    guard let r = Range(m.range, in: target) else { continue }
                    // 正規化是逐字元 1:1 替換,所以可以用 offset 對回原字串
                    let lo = target.distance(from: target.startIndex, to: r.lowerBound)
                    let hi = target.distance(from: target.startIndex, to: r.upperBound)
                    let a = text.index(text.startIndex, offsetBy: lo)
                    let b = text.index(text.startIndex, offsetBy: hi)
                    out.append(MaskBox(rect: line.subrect(a..<b).insetBy(dx: -padding, dy: -padding), kind: rule.kind,
                                       text: String(text[a..<b])))
                }
            }

            // 關鍵字:兩邊都先把 OCR 常混淆的字元折成同一個(1/I/i/l、0/o、5/s…),12/2 第四輪 Helios-API 被讀成
            // "Hel10S-API" 而漏遮。折疊是逐字元 1:1,位置可以直接對回原字串;代價是偶爾多遮到長得像的字
            let folded = Self.foldConfusables(text)
            for kw in keywords where !kw.isEmpty {
                let fkw = Self.foldConfusables(kw)
                var searchRange = folded.startIndex..<folded.endIndex
                while let r = folded.range(of: fkw, options: [.caseInsensitive], range: searchRange) {
                    let lo = folded.distance(from: folded.startIndex, to: r.lowerBound)
                    let hi = folded.distance(from: folded.startIndex, to: r.upperBound)
                    let a = text.index(text.startIndex, offsetBy: lo)
                    let b = text.index(text.startIndex, offsetBy: hi)
                    out.append(MaskBox(rect: line.subrect(a..<b).insetBy(dx: -padding, dy: -padding), kind: .keyword,
                                       text: String(text[a..<b])))
                    searchRange = r.upperBound..<folded.endIndex
                }
            }

            for matcher in dictionaryMatchers {
                for r in matcher.ranges(in: text) {
                    out.append(MaskBox(rect: line.subrect(r).insetBy(dx: -padding, dy: -padding), kind: .dictionary,
                                       text: String(text[r])))
                }
            }
        }
        return out
    }

    /// 比對關鍵字用的折疊:OCR 常互相讀錯的字元折成同一個。逐字元 1:1(長度不變)。
    static func foldConfusables(_ s: String) -> String {
        String(s.map { ch -> Character in
            switch ch {
            case "0", "O", "o": return "o"
            case "1", "I", "i", "l", "L", "|", "!": return "l"
            case "5", "S", "s": return "s"
            case "8", "B": return "b"
            case "2", "Z", "z": return "z"
            default: return ch
            }
        })
    }

    /// 逐字元 1:1 正規化(長度不變,Detector 靠這點把位置對回原字串)。
    /// 只用在數字類規則,Email 不經過這裡。小寫只收 o、l:其他小寫字母在一般英文字裡太常見。
    /// 測試:Tools/DetectorSelfTest。
    static func normalizeDigits(_ s: String) -> String {
        String(s.map { ch -> Character in
            switch ch {
            case "O", "o", "Ｏ", "ｏ", "〇", "○", "Ø", "ø": return "0"
            case "l", "I", "|", "Ｉ", "ｌ", "丨", "ǀ": return "1"
            case "Z", "Ｚ": return "2"
            case "S", "Ｓ": return "5"
            case "G", "Ｇ": return "6"
            case "B", "Ｂ": return "8"
            // 各種橫線;中文 OCR 常把「-」讀成「一」或「ー」
            case "－", "–", "—", "‐", "‑", "‒", "―", "−", "﹣", "─", "ー", "一": return "-"
            case "＋": return "+"
            case "\u{3000}": return " "
            default:
                if let v = ch.wholeNumberValue, ch.unicodeScalars.first!.value >= 0xFF10,
                   ch.unicodeScalars.first!.value <= 0xFF19 {
                    return Character(String(v))      // 全形數字 → 半形
                }
                return ch
            }
        })
    }
}
