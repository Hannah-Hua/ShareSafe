import Foundation

/// 【負責人 B】擴充字典:使用者在設定頁一鍵開啟,開啟的字典由 Detector 一起比對。
///
/// 比對規則:
///   • `words`:中文(含任何非英文字母)直接找子字串;純英文以「單字」比對(前後不能接英文字母),
///     所以 "anal" 不會遮到 "analysis"、"cock" 不會遮到 "peacock"。不分大小寫。
///   • `prefixes`:英文字根,後面可接任何字母,例如 "fuck" 會遮 fucking、fucker。
///     在設定頁的詞彙清單裡以結尾「*」表示(fuck*)。
///   • `allow`:例外詞。命中的字如果落在例外詞裡就不遮,例如「幹」在「幹部」「能幹」裡不算髒話。
///   • `patterns`:正規式,用在帳密、IP、金額這類有固定格式的東西;設定頁只顯示 note,不能修改。
///
/// words、prefixes、allow 可以在設定頁檢視與修改(`edited(entries:allow:)`),patterns 固定。
/// 新增字典:在 `all` 加一筆即可,設定頁會自動出現開關。測試:Tools/DetectorSelfTest。
struct ExtensionDictionary: Identifiable, Sendable {
    let id: String
    let name: String
    let summary: String
    var words: [String] = []
    var prefixes: [String] = []
    var allow: [String] = []
    var patterns: [Pattern] = []

    struct Pattern: Sendable {
        /// 給使用者看的說明
        let note: String
        let regex: String
    }

    static let all: [ExtensionDictionary] = [profanity, sexual, credentials, network, money]

    static func named(_ ids: some Sequence<String>) -> [ExtensionDictionary] {
        let set = Set(ids)
        return all.filter { set.contains($0.id) }
    }

    /// 設定頁的詞彙清單:一般詞 + 英文字根(結尾加 *)
    var entries: [String] { words + prefixes.map { $0 + "*" } }

    /// 套用使用者修改後的詞彙清單與例外詞(patterns 不變)
    func edited(entries: [String], allow: [String]) -> ExtensionDictionary {
        var d = self
        d.words = []
        d.prefixes = []
        for raw in entries {
            let e = raw.trimmingCharacters(in: .whitespaces)
            guard !e.isEmpty else { continue }
            if e.hasSuffix("*") {
                let base = String(e.dropLast()).trimmingCharacters(in: .whitespaces)
                guard !base.isEmpty else { continue }
                // 字根只對英文有意義;中文結尾的 * 直接當一般詞(子字串本來就會比對到後面接的字)
                if base.unicodeScalars.allSatisfy(\.isASCII) { d.prefixes.append(base) } else { d.words.append(base) }
            } else {
                d.words.append(e)
            }
        }
        d.allow = allow.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return d
    }

    // MARK: - 髒話與粗口

    static let profanity = ExtensionDictionary(
        id: "profanity",
        name: "髒話與粗口",
        summary: "幹、靠北、他媽的、fuck、shit 等常見髒話與辱罵用語(含台語、網路用語與簡體寫法)",
        words: [
            // 台灣常見(含台語諧音)
            "幹", "幹你娘", "幹恁娘", "幹拎娘", "幹你老師", "幹你老母", "幹話", "幹譙",
            "靠北", "靠杯", "靠腰", "靠夭", "靠邀", "哭爸", "哭夭",
            "機掰", "雞掰", "機歪", "雞歪", "機巴", "雞巴", "老雞掰",
            "三小", "啥小", "衝三小", "洨", "北七", "白痴", "白癡", "智障", "腦殘", "低能", "低能兒",
            "破麻", "賤人", "賤貨", "婊子", "臭婊子", "垃圾人", "人渣", "敗類", "廢物",
            "王八蛋", "混蛋", "混帳", "畜生", "畜牲", "狗娘養的", "去死", "滾開",
            "他媽的", "他媽", "你媽的", "媽的", "他娘的", "你娘", "去你的", "去你媽的",
            "操你", "操你媽", "操他媽", "我操", "肏", "屌", "屌你",
            // 中國網路常見(簡繁)
            "草泥馬", "草你媽", "尼瑪", "你妹", "特麼", "臥槽", "卧槽", "我靠",
            "傻逼", "傻B", "煞筆", "沙比", "媽逼", "妈逼", "他妈的", "妈的", "操你妈", "傻屌", "二逼", "牛逼",
            // 英文
            "wtf", "stfu", "gtfo", "fml", "damn", "crap", "dick", "prick", "wanker", "twat", "slut", "whore",
            "son of a bitch",
        ],
        prefixes: ["fuck", "motherfuck", "shit", "bitch", "bastard", "asshole", "dickhead", "cunt", "goddamn", "bullshit"],
        allow: [
            // 「幹」的正常用法
            "幹部", "幹事", "幹嘛", "幹麼", "幹什麼", "幹啥", "能幹", "才幹", "骨幹", "主幹", "樹幹", "枝幹", "軀幹",
            "幹線", "幹道", "精幹", "苦幹", "實幹", "幹練", "幹活", "幹勁", "蠻幹", "硬幹", "幹細胞", "幹員",
            "幹將", "公幹", "幹掉", "肯幹", "幹得好", "幹得不錯", "大幹", "巧幹", "幹流", "幹渠",
            // 「媽的」「他媽」「你娘」「你妹」出現在正常稱謂裡
            "媽媽的", "姑媽的", "姨媽的", "舅媽的", "大媽的", "乾媽的", "他媽媽", "你妹妹", "你娘家",
            // 其他
            "三小時", "三小姐", "三小組",
        ],
        patterns: [
            Pattern(note: "用符號擋字的英文髒話,例如 f*ck、f**k、fxck", regex: #"(?i)(?<![A-Za-z])f[*#x@u]{1,2}c?k[a-z]*"#),
            Pattern(note: "sh*t、sh!t、sh1t", regex: #"(?i)(?<![A-Za-z])sh[\*!1i]t[a-z]*"#),
            Pattern(note: "b*tch、b!tch", regex: #"(?i)(?<![A-Za-z])b[\*!1i]tch[a-z]*"#),
            Pattern(note: "a$$hole、a**hole", regex: #"(?i)(?<![A-Za-z])a[\$\*s]{2}hole"#),
        ]
    )

    // MARK: - 性相關字詞

    static let sexual = ExtensionDictionary(
        id: "sexual",
        name: "性相關字詞",
        summary: "性行為、性器官、色情內容等字詞,例如做愛、約炮、A片、porn、nude",
        words: [
            "做愛", "性交", "性愛", "口交", "肛交", "乳交", "打手槍", "打砲", "打炮", "約炮", "約砲", "一夜情", "炮友", "砲友",
            "自慰", "手淫", "射精", "內射", "顏射", "中出", "潮吹", "高潮臉",
            "陰莖", "陰道", "陰蒂", "陰唇", "陽具", "龜頭", "睪丸", "雞雞", "懶叫", "奶子", "巨乳", "爆乳", "胸部照",
            "色情", "A片", "AV女優", "成人片", "成人影片", "黃片", "毛片", "裸照", "裸體", "露點", "全裸", "私密照",
            "援交", "援助交際", "嫖妓", "嫖客", "妓女", "賣淫", "買春", "性交易", "應召", "包養",
            "淫蕩", "淫穢", "淫亂", "淫照", "騷貨", "浪貨", "3P", "多P", "群交",
            "強姦", "強暴", "迷姦", "輪姦", "性侵", "猥褻", "偷拍", "春藥", "情趣用品", "跳蛋", "按摩棒", "保險套",
            // 英文
            "sex", "sexy", "nude", "nudes", "naked", "boob", "boobs", "tits", "pussy", "cock", "cum", "horny", "anal",
            "nsfw", "xxx", "milf", "onlyfans", "camgirl", "escort",
        ],
        prefixes: ["porn", "masturbat", "orgasm", "blowjob", "handjob", "dildo", "hentai"]
    )

    // MARK: - 帳號密碼與金鑰

    static let credentials = ExtensionDictionary(
        id: "credentials",
        name: "密碼與金鑰",
        summary: "「密碼:」「password=」後面的內容,以及 API 金鑰、Token、私鑰等(工程師分享終端機或設定檔時特別有用)",
        patterns: [
            Pattern(note: "「密碼:」「password=」「token:」「api_key=」等欄位後面的值(連欄位名稱一起遮)",
                    regex: #"(?i)(?:password|passwd|pwd|passcode|pin|密碼|口令|token|secret|api[_\- ]?key|access[_\- ]?key|secret[_\- ]?key|private[_\- ]?key|client[_\- ]?secret|auth)\s*[:=：]\s*\S+"#),
            Pattern(note: "Bearer Token(Authorization 標頭)", regex: #"(?i)bearer\s+[A-Za-z0-9._~+/\-]{16,}=*"#),
            Pattern(note: "AWS Access Key(AKIA 開頭)", regex: #"AKIA[0-9A-Z]{16}"#),
            Pattern(note: "GitHub Token(ghp_、github_pat_ 開頭)", regex: #"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}"#),
            Pattern(note: "OpenAI、Anthropic 等 API 金鑰(sk- 開頭)", regex: #"sk-[A-Za-z0-9_\-]{20,}"#),
            Pattern(note: "Slack Token(xoxb-、xoxp- 開頭)", regex: #"xox[abprs]-[A-Za-z0-9\-]{10,}"#),
            Pattern(note: "Google API Key(AIza 開頭)", regex: #"AIza[0-9A-Za-z_\-]{35}"#),
            Pattern(note: "JWT(eyJ 開頭、以兩個點分成三段)", regex: #"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#),
            Pattern(note: "私鑰開頭(-----BEGIN … PRIVATE KEY-----)", regex: #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
            Pattern(note: "32 碼以上的十六進位字串(雜湊值、金鑰)", regex: #"(?<![A-Fa-f0-9])[A-Fa-f0-9]{32,}(?![A-Fa-f0-9])"#),
        ]
    )

    // MARK: - IP 位址與網址

    static let network = ExtensionDictionary(
        id: "network",
        name: "IP 位址與網址",
        summary: "IP 位址(例如 192.168.1.10)、MAC 位址與網址,避免露出內部系統位置",
        patterns: [
            Pattern(note: "IPv4 位址,例如 192.168.1.10",
                    regex: #"(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#),
            Pattern(note: "IPv6 位址", regex: #"(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}:){4,7}[0-9a-f]{1,4}(?![0-9a-f:])"#),
            Pattern(note: "MAC 位址,例如 00:1A:2B:3C:4D:5E", regex: #"(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:\-]){5}[0-9a-f]{2}(?![0-9a-f])"#),
            Pattern(note: "網址(http://、https://、www. 開頭)", regex: #"(?i)(?:https?://|ftp://|www\.)[^\s<>"'）)]+"#),
        ]
    )

    // MARK: - 金額

    static let money = ExtensionDictionary(
        id: "money",
        name: "金額",
        summary: "NT$ 1,200、$99.5、3 萬元、USD 500 這類金額(分享報價單、財報時使用)",
        patterns: [
            Pattern(note: "幣別符號在前:NT$ 1,200、$99.5、USD 500、€30",
                    regex: #"(?i)(?:NT\$|NTD|TWD|US\$|USD|HK\$|HKD|RMB|CNY|JPY|EUR|\$|＄|€|£|¥|￥)\s?\d[\d,，]*(?:\.\d+)?(?:\s?(?:萬|億|k|m))?"#),
            Pattern(note: "單位在後:3 萬元、1,500 元、200 美元",
                    regex: #"\d[\d,，]*(?:\.\d+)?\s?(?:萬元|億元|千元|百萬|元|萬|億|塊|美元|美金|日圓|日幣|歐元|人民幣|港幣|台幣|新台幣)"#),
        ]
    )
}

// MARK: - 比對

extension ExtensionDictionary {

    /// 編譯好的比對器,Detector 建立時做一次
    struct Matcher: Sendable {
        let cjkWords: [String]
        let regexes: [NSRegularExpression]
        let allow: [String]

        init(_ dict: ExtensionDictionary) {
            func isASCIIWord(_ w: String) -> Bool { w.unicodeScalars.allSatisfy { $0.isASCII } }
            cjkWords = dict.words.filter { !isASCIIWord($0) }
            var res: [NSRegularExpression] = []
            let ascii = dict.words.filter(isASCIIWord).map(NSRegularExpression.escapedPattern(for:))
            if !ascii.isEmpty {
                res.append(try! NSRegularExpression(
                    pattern: "(?<![A-Za-z])(?:\(ascii.joined(separator: "|")))(?![A-Za-z])", options: [.caseInsensitive]))
            }
            if !dict.prefixes.isEmpty {
                let p = dict.prefixes.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
                res.append(try! NSRegularExpression(pattern: "(?<![A-Za-z])(?:\(p))[A-Za-z]*", options: [.caseInsensitive]))
            }
            res += dict.patterns.map { try! NSRegularExpression(pattern: $0.regex) }
            regexes = res
            allow = dict.allow
        }

        func ranges(in text: String) -> [Range<String.Index>] {
            var hits: [Range<String.Index>] = []
            for w in cjkWords {
                var from = text.startIndex
                while let r = text.range(of: w, options: [.caseInsensitive], range: from..<text.endIndex) {
                    hits.append(r)
                    from = r.upperBound
                }
            }
            let whole = NSRange(text.startIndex..., in: text)
            for re in regexes {
                for m in re.matches(in: text, range: whole) {
                    if let r = Range(m.range, in: text), !r.isEmpty { hits.append(r) }
                }
            }
            guard !allow.isEmpty else { return hits }
            let allowed = allow.flatMap { a -> [Range<String.Index>] in
                var out: [Range<String.Index>] = [], from = text.startIndex
                while let r = text.range(of: a, options: [.caseInsensitive], range: from..<text.endIndex) {
                    out.append(r); from = r.upperBound
                }
                return out
            }
            // 命中的字整個落在某個例外詞裡 → 不遮
            return hits.filter { h in !allowed.contains { $0.lowerBound <= h.lowerBound && h.upperBound <= $0.upperBound } }
        }
    }
}
