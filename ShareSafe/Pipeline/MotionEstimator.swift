import CoreVideo
import Foundation

/// 【負責人 A(拆分後)】估計兩幀之間的垂直捲動位移。
///
/// 建議作法(擇一,先做簡單的):
///   1. VNTranslationalImageRegistrationRequest(注意座標系與正負號,用合成圖驗證)
///   2. 縮成灰階後,逐列 hash 比對找最佳 dy
/// 成功後務必做殘差檢查:把上一幀位移後與新幀重疊區比較,差異太大就回傳 nil(→ 凍結)。
/// 有固定表頭 / 側欄時,應只在「捲動的內容區」估計。
struct MotionEstimator: MotionEstimating {
    func estimate(previous: CVPixelBuffer, current: CVPixelBuffer) -> MotionEstimate? {
        // TODO(A):實作。M1 階段回傳 nil,代表「一律當作無法估計」,FrameGate 會凍結並整幀 OCR。
        return nil
    }
}
