import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

// MARK: - 全專案共用的資料型別與介面約定
//
// 座標約定(非常重要,三個人都要遵守):
//   • 單位是「像素」,對應擷取 CVPixelBuffer 的尺寸
//   • 原點在「左上角」,y 向下
//   • Vision 是「左下角原點、0~1 normalized」,轉換只在 OCRService 內做一次
//   • CoreImage 是「左下角原點」,轉換只在 Compositor 內做一次

/// 擷取到的一幀(A 產出 → C 的 FrameGate 消費)
struct CapturedFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let seq: UInt64
    /// ScreenCaptureKit 回報的變動區域(像素、左上角原點);可能為空
    let dirtyRects: [CGRect]
    let timestamp: CMTime

    var size: CGSize {
        CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    }
}

/// OCR 辨識出的一行文字(B 產出)
struct TextLine: @unchecked Sendable {
    let text: String
    /// 整行的外框
    let rect: CGRect
    /// 取得字串中某一段的外框(敏感資料常只是一行裡的一小段)
    let subrect: (Range<String.Index>) -> CGRect
}

enum SensitiveKind: String, Sendable {
    case email, phone, nationalID, longDigits, keyword
    /// 擴充字典(髒話、帳密金鑰等)命中的字
    case dictionary
}

/// 要遮蔽的區域(B 產出)
struct MaskBox: Sendable {
    let rect: CGRect
    let kind: SensitiveKind
    /// 被遮住的那段字(OCR 讀到的原樣),給「點一下解除誤遮」用;只留在本機記憶體,不寫入任何檔案
    var text: String = ""
}

/// 捲動位移估計結果(A 的 MotionEstimator 產出 → C 的 FrameGate 使用)
struct MotionEstimate: Sendable {
    /// 內容垂直位移(像素,正值=內容往下移)
    let dy: CGFloat
    /// 位移後與新幀重疊區的殘差(0~1,越大代表估計越不可信)
    let residual: Double
}

// MARK: - 模組介面

protocol OCRProviding: Sendable {
    /// roi 為像素座標(左上角原點);nil 代表整幀
    func recognize(_ buffer: CVPixelBuffer, roi: CGRect?) async throws -> [TextLine]
}

protocol Detecting: Sendable {
    func maskBoxes(for lines: [TextLine]) -> [MaskBox]
}

protocol MotionEstimating: Sendable {
    /// 回傳 nil 代表無法估計 → FrameGate 應該進入凍結
    func estimate(previous: CVPixelBuffer, current: CVPixelBuffer) -> MotionEstimate?
}

protocol FramePresenting: AnyObject, Sendable {
    /// masks:敏感資料遮蔽框;covers:尚未驗證的覆蓋區。兩者都用實心色塊畫。
    func present(_ frame: CapturedFrame, masks: [CGRect], covers: [CGRect])
}
