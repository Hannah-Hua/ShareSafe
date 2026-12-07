# ShareSafe

會議螢幕分享的即時敏感資訊遮蔽工具(PoC)。擷取單一視窗 → 本機 OCR → 規則比對 → 遮蔽後輸出到獨立的「分享視窗」,Google Meet 只分享這個視窗。

## 開始

1. 用 Xcode 開啟 `ShareSafe.xcodeproj`,執行 `ShareSafe` scheme(需要 macOS 14+)。
2. **簽章**:Target → Signing & Capabilities → Team 選你自己的(免費 Apple ID 即可)。
   用預設的 ad-hoc 簽章,每次重新編譯後「螢幕錄製」權限都會失效,需要重新授權。
3. 第一次執行按「授權螢幕錄製」,授權後**重新開啟 App**。
4. 按「開始保護」→ 選「保護視窗」或「保護整個螢幕」→ 系統選擇器(和 Google Meet 同一個)在真實畫面上點選
   → 立刻開始,會跳出「ShareSafe 分享視窗」,第一張驗證完成前是全黑(fail-closed)。
   可以選其他桌面 / 全螢幕(F3)的視窗;擷取中按「更換畫面…」可直接換對象,分享視窗不會關掉,Meet 不會斷。
   保護整個螢幕時會自動排除 ShareSafe 自己的視窗。在 Meet 一律分享「ShareSafe 分享視窗」。
   清晰度(預設「高」)、遮蔽方式(預設霧面,可改黑色色塊)、自動偵測項目開關(預設全開)、擴充字典(預設全關)、自訂關鍵字都在「設定」頁(⌘,)調整,
   會記住;不調整就用預設值。
   **分享中的講者控制**:
   - 緊急遮蔽:任何時候按 `⌃⌥⌘B`(或主視窗、選單列的「暫停畫面」),分享視窗立刻全黑,再按一次恢復。
   - 固定遮蔽區:在分享視窗上拖曳框出一塊,這塊一律遮住(和遮蔽方式設定相同,預設霧面;不靠 OCR、不縮小);換保護對象或停止時清除。
   - 解除誤遮:按住 `⌥` 點遮蔽框,那段字加入「不遮清單」(設定頁可移除);`⌥` 點固定遮蔽區則刪除它。
   - 通知:保護整個螢幕時預設排除通知中心,LINE、Slack 等通知不會出現在分享畫面(設定頁可關)。
   - 選單列圖示:看狀態、暫停、換畫面、停止,不用切回主視窗。
   - 分享視窗全螢幕(主視窗、小窗「⋯」、選單列):Meet 分享單一視窗時會連標題列一起拍到,全螢幕後與會者只看到畫面內容。
   - 浮動狀態小窗:保護中才出現,浮在所有視窗與桌面最上層,可暫停、停止;點狀態文字會打開分享視窗,方便馬上框選或解除誤遮。有瀏海的 MacBook 切到選單很多的 App 時,
     選單列圖示會被系統藏到瀏海後面,這個小窗一定看得到;它設定成任何螢幕擷取都拍不到,與會者看不到。
5. 診斷:設環境變數 `SHARESAFE_DUMP_DIR=/某資料夾` 後執行,位移估計失敗的前後幀會存成 PNG(最多 12 組),可離線重播分析。
6. 每幀的處理紀錄寫在 `~/Library/Application Support/ShareSafe/metrics-*.csv`。

> 不要把 build 輸出放在桌面或 iCloud 同步的資料夾底下(codesign 會因延伸屬性失敗)。
> 在 Xcode 裡執行不會有這個問題;用 `xcodebuild` 請加 `-derivedDataPath` 指到桌面以外的位置。

## 目前狀態:M2 簡化版

擷取 → 整幀 OCR → 遮蔽 → 輸出。`FrameGate` 會逐列比對前後幀:畫面完全沒變就不處理,有變動就整幀 OCR,驗證完才輸出,失敗就維持上一張已驗證的畫面(fail-closed)。
畫面停下來後會用分條 OCR 再複查一次,補整幀漏讀的行。延遲約 0.6 秒。

**與分工表的出入**:分工表設計的「局部 OCR + 捲動位移 + 先蓋住再揭開」**尚未做**。實測局部 OCR 不可靠(同一行 Email 整幀讀得到、局部 ROI 會讀成 `mliu45Cexample.net`),
Excel 的平滑捲動是子像素位移、逐列比對也對不上。`CoverageMap` 與 `MotionEstimator` 已完成但尚未接進驗證流程(位移估計只用於狀態分類)。
實測數據與已知限制見 [TestMatrix.md](TestMatrix.md)。

**終端機漏遮(12/2)**:前幾輪錄影漏遮 23–33%。查出來不是遮蔽框位置或閘門流程,而是 App 的 OCR 把字讀錯、`Detector` 沒接住
(`@` 讀成 `C`/`p`/`P`、市話開頭 `0` 讀成 `9`、關鍵字 `Helios-API` 讀成 `Hel10S-API`)。`Detector` 補規則後第四輪降到 1.0%(Email、電話、身分證 0 洩漏);
關鍵字折疊與 p/P 的 Email 規則是第四輪之後才補的,還沒重錄驗證。OCR 還可能讀錯成沒出現過的組合,漏遮不保證歸零。

> 實測(單一視窗擷取):ScreenCaptureKit 的 `dirtyRects` 只要內容有變就回報整張畫面,**不能用來找變動區域**,
> 所以 `FrameGate` 自己比對前後幀(見 `CaptureService.swift`)。

## 目錄與分工

| 路徑 | 內容 | 負責 |
|---|---|---|
| `ShareSafe/Capture/` | ScreenCaptureKit 擷取、系統畫面選擇器(`SharingPicker`) | A |
| `ShareSafe/Render/` | Compositor、輸出視窗 | A |
| `ShareSafe/Metrics/` | CSV 指標 | A |
| `ShareSafe/Pipeline/MotionEstimator.swift` | 捲動位移估計 | A(拆分後) |
| `ShareSafe/Pipeline/OCRService.swift` | Vision OCR | B |
| `ShareSafe/Pipeline/Detector.swift` | 正規式與關鍵字 | B |
| `ShareSafe/Pipeline/MaskRefiner.swift` | 遮蔽框精修 | B |
| `ShareSafe/Pipeline/ExtensionDictionary.swift` | 擴充字典(髒話、性相關、密碼金鑰、IP 網址、金額) | B |
| `ShareSafe/App/DictionaryEditorView.swift` | 擴充字典編輯頁(檢視、新增、修改、刪除詞彙) | B |
| `ShareSafe/Controls/` | 講者控制:緊急遮蔽快捷鍵、固定遮蔽區、不遮清單(`ProtectionControls`、`GlobalHotKey`) | B |
| `ShareSafe/App/MenuBarContent.swift`、`StatusPanel.swift` | 選單列圖示的選單、保護中的浮動狀態小窗 | B |
| `ShareSafe/App/`(其餘) | 主畫面、設定頁、`AppModel` | 全員 |
| `Tools/` | 測試資料產生器 | B |
| `ShareSafe/Pipeline/FrameGate.swift` | fail-closed 閘門:畫面沒變不處理、有變動整幀 OCR 後才輸出(局部更新尚未做,見 TestMatrix.md) | C |
| `ShareSafe/Pipeline/FrameGateDiagnostics.swift` | 診斷輸出(只在設 `SHARESAFE_DUMP_DIR` 時動作) | C |
| `ShareSafe/Pipeline/CoverageMap.swift` | 已驗證區域地圖(保留給之後的局部更新,目前未接入) | C |
| `Tools/` | 洩漏檢查器 | C |
| `ShareSafe/Core/Models.swift` | 共用型別與介面約定(三人共同維護) | 全員 |

## 座標約定

全專案統一:**像素、左上角原點**。Vision(左下角、normalized)只在 `OCRService` 轉換,CoreImage(左下角)只在 `Compositor` 轉換。

## 里程碑

- **M1(D3–5)**:整幀閘門,Meet 可分享。← 骨架已到這裡
- **M2(D8–10)**:原定 dirtyRects 局部 OCR、捲動位移與覆蓋、凍結回退。← 實際做成簡化版:狀態分類 + 整幀 OCR(見上方「目前狀態」)。
- D11–12:測試矩陣與洩漏檢查;D13–14:報告與 demo。

## Tools/

測試用工具,不屬於 App、不會被 Xcode 編譯。流程:產生測資 → 用 ShareSafe 遮蔽並錄下觀眾端畫面 → 洩漏檢查器逐格 OCR 比對。

- `generate_test_data.py`:產生虛構客戶 Excel、終端機 log、答案清單 `ground_truth.json`、自訂關鍵字 `keywords.txt`,輸出到 `Tools/out/`(已 gitignore)。子指令 `all` / `excel` / `log` / `stream`,相同 `--seed` 結果相同;`--money-sensitive` 把金額記成敏感答案(App 開金額字典時用,檢查器加 `--kinds ...,money`)。
- `leak_checker.py`:`ffmpeg` 切幀後,對每張圖 OCR + 與答案清單比對,統計洩漏,報告輸出到 `Tools/out/leak_report/<label>/`。規則刻意獨立於 App 的 `Detector`。先用 `--label baseline` 對未遮蔽的錄影校準檢查器本身。需要 `ffmpeg` 與 `swiftc`。
- `vision_ocr.swift`:檢查器使用的獨立 Vision OCR 小工具,由 `leak_checker.py` 自動編譯。
- `DetectorSelfTest/`:Detector 規則與 OCR 混淆字正規化的測試(不需 Vision,1 秒內),包含從錄影 dump 取出的真實 OCR 讀錯案例(`@` 讀成 C/P、`0` 讀成 9、關鍵字 `Hel10S-API`)。
- `ReplayDetect/`:離線重放。把存成 PNG 的畫面(例如 dump 或沒遮蔽的來源畫面)丟進 App 自己的 `OCRService` + `Detector`,印出每行讀到什麼、有沒有被遮,可輸出畫上遮蔽框的圖。用來對照 `leak_checker` 的獨立 OCR。編譯指令在 `main.swift` 開頭。
- `RecordingChecklist.md`:錄影步驟清單(每輪:產生資料 → 保護來源 → 錄分享視窗 → 跑檢查器)。**錄影要先裁出分享視窗再檢查**,不裁會把沒遮蔽的來源也算成洩漏。
- `OCRServiceSelfTest/`:在已知位置畫字後跑真的 Vision,驗證整幀 / ROI / 行內 subrect 的座標轉換,並比較 `.fast` 與 `.accurate` 耗時。
- `MaskRenderSelfTest/`:遮蔽框精修(`MaskRefiner`,縮到剛好蓋住字)與霧面遮法的測試;加輸出路徑參數會產生「原圖 / 舊版黑框 / 新版霧面」對照圖。
- `FrameGateSelfTest/`:`FrameGate` 與 `CoverageMap`(假 OCR + 合成畫面):每次輸出敏感行都必須被蓋住、沒變的幀不處理、OCR 失敗不輸出、狀態分類、整幀漏讀由複查補上、視窗縮放重新驗證、快速連續變動只處理最新幀。
- `MotionEstimatorSelfTest/`:用合成圖驗證捲動位移 `dy` 的正負號與殘差檢查。
- `MetricsLoggerSelfTest/`:驗證 CSV 的 fps、延遲、CPU/GPU 欄位。
- `PresenterControlsSelfTest/`:講者控制的測試:分享視窗座標換算(含黑邊)、固定遮蔽區合成(霧面蓋掉底下的字、黑色色塊整塊實心黑,都不縮小)、不遮清單(含 Email 片段框)、快捷鍵註冊。
- `CompositorBenchmark/`:量測不同解析度、遮蔽框數量下 `Compositor` 的每幀耗時。
  以上的編譯指令寫在各自 `main.swift` 開頭,全部通過時結束碼為 0。
- `summarize_metrics.py`:整理 `metrics-*.csv`,分開統計每次執行的 OCR 時間,以及 OCR 以外(Detector + Compositor)的時間。
- `AppIcon/`:產生 App 圖示的腳本(`make_icons.sh`)。
- `Tools/.venv/`:本機 Python 虛擬環境(已 gitignore)。
