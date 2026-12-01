import Foundation

/// 【負責人 B】擴充字典:使用者在設定頁一鍵開啟,開啟的字典由 Detector 一起比對。
///
/// 比對規則:
///   • `words`:中文(含任何非英文字母)直接找子字串;純英文以「單字」比對(前後不能接英文字母),
///     所以 "anal" 不會遮到 "analysis"、"cock" 不會遮到 "peacock"。不分大小寫。
///   • `prefixes`:英文字根,後面可接任何字母,例如 "fuck" 會遮 fucking、fucker。
///   • `allow`:例外詞。命中的字如果落在例外詞裡就不遮,例如「幹」在「幹部」「能幹」裡不算髒話。
///   • `patterns`:正規式,用在帳密、IP、金額這類有固定格式的東西。
///
/// 新增字典:在 `all` 加一筆即可,設定頁會自動出現開關。測試:Tools/DetectorSelfTest。
struct ExtensionDictionary: Identifiable, Sendable {
    let id: String
    let name: String
    let summary: String
    var words: [String] = []
    var prefixes: [String] = []
    var allow: [String] = []
    var patterns: [String] = []

    static let all: [ExtensionDictionary] = [profanity, sexual, credentials, network, money]

    static func named(_ ids: some Sequence<String>) -> [ExtensionDictionary] {
        let set = Set(ids)
        return all.filter { set.contains($0.id) }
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
            // 用符號擋字的英文髒話:f*ck、f**k、sh!t、b*tch、a$$hole
            #"(?i)(?<![A-Za-z])f[*#x@u]{1,2}c?k[a-z]*"#,
            #"(?i)(?<![A-Za-z])sh[\*!1i]t[a-z]*"#,
            #"(?i)(?<![A-Za-z])b[\*!1i]tch[a-z]*"#,
            #"(?i)(?<![A-Za-z])a[\$\*s]{2}hole"#,
            #"(?i)(?<![A-Za-z])(?:wtf|stfu|gtfo|fml)(?![A-Za-z])"#,
            #"(?i)(?<![A-Za-z])(?:damn|crap|dick|prick|wanker|twat|slut|whore)(?![A-Za-z])"#,
            #"(?i)son of a bitch"#,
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
        ],
        prefixes: ["porn", "masturbat", "orgasm", "blowjob", "handjob", "dildo", "hentai"],
        patterns: [
            #"(?i)(?<![A-Za-z])(?:sex|sexy|nude|nudes|naked|boobs?|tits|pussy|cock|cum|horny|anal|nsfw|xxx|milf|onlyfans|camgirl|escort)(?![A-Za-z])"#,
        ]
    )

    // MARK: - 帳號密碼與金鑰

    static let credentials = ExtensionDictionary(
        id: "credentials",
        name: "密碼與金鑰",
        summary: "「密碼:」「password=」後面的內容,以及 API 金鑰、Token、私鑰等(工程師分享終端機或設定檔時特別有用)",
        patterns: [
            // 欄位名稱 + 冒號或等號 + 值:整段遮住
            #"(?i)(?:password|passwd|pwd|passcode|pin|密碼|口令|token|secret|api[_\- ]?key|access[_\- ]?key|secret[_\- ]?key|private[_\- ]?key|client[_\- ]?secret|auth)\s*[:=：]\s*\S+"#,
            #"(?i)bearer\s+[A-Za-z0-9._~+/\-]{16,}=*"#,
            #"AKIA[0-9A-Z]{16}"#,                                   // AWS Access Key
            #"gh[pousr]_[A-Za-z0-9]{30,}"#,                          // GitHub Token
            #"github_pat_[A-Za-z0-9_]{30,}"#,
            #"sk-[A-Za-z0-9_\-]{20,}"#,                              // OpenAI / Anthropic 等
            #"xox[abprs]-[A-Za-z0-9\-]{10,}"#,                       // Slack
            #"AIza[0-9A-Za-z_\-]{35}"#,                              // Google API Key
            #"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#,   // JWT
            #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
            #"(?<![A-Fa-f0-9])[A-Fa-f0-9]{32,}(?![A-Fa-f0-9])"#,    // 長串十六進位(雜湊、金鑰)
        ]
    )

    // MARK: - IP 位址與網址

    static let network = ExtensionDictionary(
        id: "network",
        name: "IP 位址與網址",
        summary: "IP 位址(例如 192.168.1.10)、MAC 位址與網址,避免露出內部系統位置",
        patterns: [
            #"(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#,
            #"(?i)(?<![0-9a-f:])(?:[0-9a-f]{1,4}:){4,7}[0-9a-f]{1,4}(?![0-9a-f:])"#,
            #"(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:\-]){5}[0-9a-f]{2}(?![0-9a-f])"#,
            #"(?i)(?:https?://|ftp://|www\.)[^\s<>"'）)]+"#,
        ]
    )

    // MARK: - 金額

    static let money = ExtensionDictionary(
        id: "money",
        name: "金額",
        summary: "NT$ 1,200、$99.5、3 萬元、USD 500 這類金額(分享報價單、財報時使用)",
        patterns: [
            #"(?i)(?:NT\$|NTD|TWD|US\$|USD|HK\$|HKD|RMB|CNY|JPY|EUR|\$|＄|€|£|¥|￥)\s?\d[\d,，]*(?:\.\d+)?(?:\s?(?:萬|億|k|m))?"#,
            #"\d[\d,，]*(?:\.\d+)?\s?(?:萬元|億元|千元|百萬|元|萬|億|塊|美元|美金|日圓|日幣|歐元|人民幣|港幣|台幣|新台幣)"#,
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
            res += dict.patterns.map { try! NSRegularExpression(pattern: $0) }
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
