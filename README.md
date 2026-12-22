# ShareSafe

會議螢幕分享的即時敏感資訊遮蔽工具(macOS,課程 PoC)。

擷取單一視窗或整個螢幕 → 本機 Vision OCR → 規則比對(Email、電話、身分證、自訂關鍵字、擴充字典)→ 遮蔽後輸出到獨立的「ShareSafe 分享視窗」。
會議軟體只分享該視窗。無網路依賴,無第三方套件,純 Swift / SwiftUI / ScreenCaptureKit / Vision / CoreImage。

核心設計是 **fail-closed**:一幀沒驗證完就不輸出(首幀驗證前全黑),OCR 失敗就維持上一張已驗證的畫面。

## 建置與執行

需求:macOS 14+、Xcode 16+(專案為 objectVersion 77;已在 Xcode 27.2 / macOS 27.2 驗證)。

```bash
open ShareSafe.xcodeproj        # scheme: ShareSafe,⌘R
```

或命令列:

```bash
xcodebuild -project ShareSafe.xcodeproj -scheme ShareSafe -configuration Debug \
  -derivedDataPath ~/ShareSafeBuild build
```

- **`-derivedDataPath` 不要放桌面或 iCloud 同步資料夾**,codesign 會因 extended attributes 失敗。
- `xcshareddata/` 被 gitignore,clone 後 Xcode 會自動產生 `ShareSafe` scheme。

### 螢幕錄製權限

首次執行按主畫面「授權螢幕錄製」,在 系統設定 → 隱私權與安全性 → 螢幕與系統錄音 允許後,**必須重開 App**。
**每次重新編譯後權限都會失效**,需重新授權並重開 App。
權限不足時分享視窗會維持全黑,這是 fail-closed 的預期行為。

### 最短驗證路徑

1. 開一個文字視窗,內容放 `test.user@example.com`、`0912-345-678`、`A123456789`。
2. 主畫面「開始保護」→「保護視窗」→ 在系統選擇器點該視窗。

預設:清晰度高(2x)、霧面遮蔽、內建偵測全開、擴充字典全關、保護整個螢幕時排除通知中心。設定(⌘,)存 `UserDefaults`,保護中不可改。

## 測試

```bash
Tools/run_selftests.sh          # 全部 7 組,約 1 分鐘(OCRService / MaskRender 會真的跑 Vision)
Tools/run_selftests.sh --fast   # 略過需要 Vision 的兩組
```

每組由 `swiftc` 直接編譯相關原始檔 + `Tools/*SelfTest/main.swift`,不需要螢幕錄製權限,輸出 `PASS`/`FAIL`,全過時結束碼為 0。2026-12-22 全數通過。

| 測試 | 重點 |
|---|---|
| `DetectorSelfTest` | 規則與 OCR 混淆字正規化(含真實錄影的誤讀案例:`@`→`C`/`P`、`0`→`9`、`Hel10S-API`) |
| `FrameGateSelfTest` | 不變式:每次 present,每個敏感行的每一列都被 mask 或 cover 蓋住;無變動不處理;OCR 失敗不輸出;resize 重新驗證 |
| `MotionEstimatorSelfTest` | 位移 `dy` 正負號與殘差檢查 |
| `PresenterControlsSelfTest` | 座標換算、固定遮蔽區合成、不遮清單、全域快捷鍵註冊 |
| `OCRServiceSelfTest` | 整幀 / ROI / 行內座標轉換、`.fast` vs `.accurate` |
| `MaskRenderSelfTest` | `MaskRefiner` 與霧面合成 |
| `MetricsLoggerSelfTest` | CSV 欄位 |

另有 `CompositorBenchmark`(合成耗時)與 `ReplayDetect`(離線把 PNG 丟進 App 的 OCR + Detector),編譯指令在各自 `main.swift` 開頭。

## 架構

```
ShareSafe/
  App/        SwiftUI 介面;AppModel 串接整條流程與設定
  Capture/    CaptureService(SCStream、排除自己與通知中心)、SharingPicker(SCContentSharingPicker)
  Pipeline/   FrameGate → OCRService → Detector(+ExtensionDictionary) → MaskRefiner
              MotionEstimator、CoverageMap(已實作,未接入驗證流程)
  Render/     Compositor(CoreImage 遮蔽)、OutputPresenter(分享視窗)
  Controls/   ProtectionControls(固定遮蔽區、不遮清單)、GlobalHotKey(⌃⌥⌘B 緊急遮蔽)
  Metrics/    MetricsLogger
  Core/       Models.swift 共用型別與介面約定
Tools/        自動測試、測資產生器、洩漏檢查器(不被 Xcode 編譯)
```

**座標約定**:全專案像素、左上角原點。Vision(左下、normalized)只在 `OCRService` 轉換,CoreImage 只在 `Compositor` 轉換。

**FrameGate**:逐列比對前後幀(ScreenCaptureKit 的 `dirtyRects` 只要有變就回報整張,實測無法用來找變動區);有變動就整幀 OCR,驗證完才輸出;畫面靜止後再用分條 OCR 複查,補整幀漏讀的行。

## 已知限制

- **漏遮不保證為零**。漏遮主因是 OCR 讀錯而 `Detector` 比不上,不是遮蔽框位置或閘門流程。終端機情境補規則後從 23–33% 降到 1.0%(Email / 電話 / 身分證 0 洩漏);之後補的關鍵字折疊與 p/P Email 規則尚未重錄驗證。完整情境與數據見 [TestMatrix.md](TestMatrix.md)。
