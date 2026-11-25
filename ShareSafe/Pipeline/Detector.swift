import CoreGraphics
import Foundation

/// 【負責人 B】敏感資料偵測:正規式 + 關鍵字。原則:寧可多遮,不要漏遮。
struct Detector: Detecting {

    var keywords: [String] = []
    /// 遮蔽框外擴的像素,避免字邊緣露出
    var padding: CGFloat = 3

    private struct Rule {
        let kind: SensitiveKind
        let regex: NSRegularExpression
        /// true:在「數字正規化」後的字串比對(O→0、l→1、全形→半形),用來容忍 OCR 誤判
        let useDigitNormalized: Bool
    }

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }

    private static let rules: [Rule] = [
        Rule(kind: .email, regex: rx(#"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"#), useDigitNormalized: false),
        Rule(kind: .phone, regex: rx(#"(?<!\d)09\d{2}[-\s]?\d{3}[-\s]?\d{3}(?!\d)"#), useDigitNormalized: true),
        Rule(kind: .phone, regex: rx(#"\+886[-\s]?9\d{2}[-\s]?\d{3}[-\s]?\d{3}"#), useDigitNormalized: true),
        Rule(kind: .phone, regex: rx(#"(?<!\d)0\d{1,2}[-\s]\d{6,8}(?!\d)"#), useDigitNormalized: true),
        Rule(kind: .nationalID, regex: rx(#"(?<![A-Za-z])[A-Z][12]\d{8}(?!\d)"#), useDigitNormalized: false),
        // 保守兜底:連續 7 位以上數字一律遮
        Rule(kind: .longDigits, regex: rx(#"\d{7,}"#), useDigitNormalized: true),
    ]

    func maskBoxes(for lines: [TextLine]) -> [MaskBox] {
        var out: [MaskBox] = []
        for line in lines {
            let text = line.text
            let digitNorm = Self.normalizeDigits(text)

            for rule in Self.rules {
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
        }
        return out
    }

    /// 逐字元 1:1 正規化(長度不變)。TODO(B):補更多 OCR 常見混淆字,並加單元測試。
    static func normalizeDigits(_ s: String) -> String {
        String(s.map { ch -> Character in
            switch ch {
            case "O", "o", "Ｏ", "ｏ": return "0"
            case "l", "I", "|", "Ｉ", "ｌ": return "1"
            case "－", "–", "—": return "-"
            case "＋": return "+"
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
