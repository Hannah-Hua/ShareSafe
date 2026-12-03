# 給 A、B:根據 C 的測試結果,接下來要做什麼(2026-12-03)

背景(一句話):C 在 12/2–12/3 錄了 8 個情境。**漏遮幾乎都是 App 的 OCR 把字讀錯、Detector 比不上**,不是遮蔽框位置或 FrameGate 流程的問題。
完整數字與例子在 `TestMatrix.md`(第 2 節、第 4 節 #7–#10);精簡版在 `DocUpdate_C.md`。

## B(Joe)

**1. 修 Detector(最優先,`Detector.swift` 是你的檔案,對策請你決定)**
下面是真實錄影裡 OCR 讀錯、沒被遮的例子。每一條請補進 `DetectorSelfTest`,補完請通知 C 重錄 Excel 確認。

| 類型 | 例子(OCR 實際讀到什麼) | 目前為什麼比不上 |
|---|---|---|
| 身分證只讀到前半截 | `V252711116` → `V25271`、`V252711` | 規則要 10 個字 |
| 身分證讀成顛倒亂碼 | `H229042284` → `t8てZDO6ZZH` | 沒有可比對的字串(可考慮把「讀不出合理內容的格子」保守遮住) |
| 關鍵字讀錯字 | `Project-Orion` → `Proiect-Orion`、`Project-Onion`、`Project-Onon`、`Project-Oron` | 關鍵字是完整字串比對 |
| Email 的 `@` 消失 | `jason.lin+work@example.com` → `jason.lintworkexample.com` | 只處理 `@` 被讀成 C/p/P/G/Q |
| Email 亂碼 | `emily chano+Work @examnle co.uk`、`yjun.mutwork wexample.ner` | 錯字太多 |
| Email 被拆成兩段 | `1ogin ok user=yating_` + `_nsulexample.Co.uK` | 兩段各自都比不上 |
| 電話數字間插空白 | 全形 `０９０３ ９１１ ７１８` → `0903 911 7 1 8` | 分段規則不容許每個數字間有空白 |

**2. Review 我已併入 main 的 Detector 規則**(PR #4):`@` 讀成 C/G/Q 的 Email、開頭 9 的市話、關鍵字折疊、已知信箱網域前接 p/P/9 的 Email。12/3 重錄確認這些有效,但沒有人 review 過。

**3. 確認 `.fast` 的漏遮率**:在 1500×1892 的 Excel 畫面,`.fast` 比 `.accurate` 少找到 5%–28% 的遮蔽框,所以雙層策略的 `.fast` 驗證可能不安全。`fastIsSafe` 目前也還沒接進 FrameGate。

**4. 測資與錄影(你的檔案與字典)**
- `generate_test_data.py --hard` 目前只影響手機號碼;身分證、Email 的困難格式還沒有,請補。
- 錄 #13 的身分證/Email 困難格式、#15 金額字典(步驟見 `RecordingTodo.md`)。

## A(米)

**1. 確認合成耗時的數字**:分工表寫「OCR 以外中位數 2.7–15 ms、約 48 個遮蔽框」,C 在 Debug 下測到 250 個框約 650 ms–1.5 s。請確認那 15 次執行是 Debug 還是 Release、遮蔽框數量是多少。

**2. 視窗縮放時 App 收到的畫面尺寸沒變(CaptureService)**:12/3 縮放終端機視窗,metrics 的畫面尺寸全程 1188×798,所以 FrameGate「尺寸一變就整幀 OCR」的路徑沒被觸發。請看 ScreenCaptureKit 的串流設定,是否視窗縮放時沒更新擷取尺寸;這也決定 #7 能不能被真實驗證。

**3. 1x 的 MotionEstimator 殘差門檻 0.03 還沒實測**:請在 1x 擷取下實測,並錄 #11(1x 解析度)。

**4. 延遲偏高要查原因(MetricsLogger 是你的)**:Excel 兩輪 `ocr_ms` 中位數 1.1–1.4 秒、延遲 1.6–1.9 秒,終端機只有約 0.4 / 0.55 秒。不確定是開 dump、遮蔽框數量,還是 Excel 畫面較大;報告用「約 0.6 秒」之前要先確認。

**5. 窗口邊緣被切半的列**:最下緣或凍結表頭下方被切半的那一列 OCR 讀不出來、沒遮到(已知限制 #3)。可評估對策:擷取時裁掉被切到的那一列,或把貼著上下緣的整條帶狀區一律遮住。

**6. 錄 #14 全螢幕 / 其他桌面**(步驟見 `RecordingTodo.md`)。

## 兩個人都要注意

- 錄影前才產生資料(`generate_test_data.py` 會覆寫答案清單)。
- 錄完先把 `SHARESAFE_DUMP_DIR` 資料夾複製到別處,不要移動原本的(之前分析中途 dump 被移走,有一輪原因查不到)。
- 錄影要裁出分享視窗再用 `leak_checker.py --fps 10` 檢查。
