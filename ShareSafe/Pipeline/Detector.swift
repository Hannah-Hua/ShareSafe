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
                    out.append(MaskBox(rect: line.subrect(a..<b).insetBy(dx: -padding, dy: -padding), kind: rule.kind))
                }
            }

            for kw in keywords where !kw.isEmpty {
                var searchRange = text.startIndex..<text.endIndex
                while let r = text.range(of: kw, options: [.caseInsensitive], range: searchRange) {
                    out.append(MaskBox(rect: line.subrect(r).insetBy(dx: -padding, dy: -padding), kind: .keyword))
                    searchRange = r.upperBound..<text.endIndex
                }
            }

            for matcher in dictionaryMatchers {
                for r in matcher.ranges(in: text) {
                    out.append(MaskBox(rect: line.subrect(r).insetBy(dx: -padding, dy: -padding), kind: .dictionary))
                }
            }
        }
        return out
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
