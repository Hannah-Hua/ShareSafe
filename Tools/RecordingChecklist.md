# 錄影步驟清單(補完 TestMatrix 的 ⬜ 與 ⚠️)

每一輪都是:**產生資料 → 開 ShareSafe 保護來源視窗 → 錄「ShareSafe 分享視窗」→ 跑檢查器**。
錄的是觀眾端看到的畫面(ShareSafe 分享視窗),不是來源視窗。每輪結束把結果填回 `TestMatrix.md`。

## 共同準備
1. 在專案根目錄用 Xcode 執行 ShareSafe(Debug 已改 `-O`),螢幕錄製權限已授權。
2. 設定頁:清晰度「高」(2x)、遮蔽方式預設霧面。**每輪記下設定**,寫進報告。
3. 設環境變數 `SHARESAFE_DUMP_DIR=<資料夾>`(在 Xcode scheme → Run → Environment Variables),漏遮時可離線重播。
4. 每輪錄完,保存 `~/Library/Application Support/ShareSafe/metrics-*.csv`(對應那一輪)。
5. 檢查器指令(每輪共用):
   ```
   python3 Tools/leak_checker.py <錄影檔> --fps 10 --label <輪次名>
   ```
   報告在 `Tools/out/leak_report/<輪次名>/summary.md`。
   **`--fps 10` 要用**:之前每秒只切 3 格,可能漏看短暫閃現。
6. 每種來源先對「沒遮蔽的來源視窗錄影」跑一次 `--label baseline`,確認檢查器本身讀得到(0 洩漏才有意義)。

---

## 第 1 輪:終端機漏遮診斷(待測 1,對應矩陣 #3)
- 資料:`python3 Tools/generate_test_data.py stream --rate 2 --count 200`
- App:設定頁自訂關鍵字加 `Atlas-DB`(或貼 `Tools/out/keywords.txt`)。
- 做法:在終端機執行產生器印出的 log,錄約 100 秒,不要碰視窗。
- 跑檢查器後看:
  - 漏遮格數與比例(上次 14.7%)。
  - 哪一行漏、漏多久;到 `SHARESAFE_DUMP_DIR` 看那幾格的 OCR 結果(是 OCR 沒讀到,還是讀到但 Detector 沒中)。
- 填回:矩陣 #3、第 2 節終端機表格。

## 第 2 輪:Excel + 自訂關鍵字(待測 2,對應 #1、#2、#10)
- 資料:`python3 Tools/generate_test_data.py all`,開 `Tools/out/customers.xlsx`。
- App:自訂關鍵字貼入 `Tools/out/keywords.txt`。
- 做法:靜止 10 秒 → 慢速往下捲 20 秒 → 停 5 秒。
- 預期:keyword 也 0 洩漏(上次 54 格全是 keyword,因為沒設)。
- 填回:矩陣 #1、#2、#10。

## 第 3 輪:快速捲動(待測 3,對應 #4)
- 資料:終端機 `cat Tools/out/terminal_log.txt`(整份 log 瞬間刷過),或 Excel 拖滾動條快速上下。
- 做法:各做 3 次,每次之間停 3 秒。
- 看:刷過去的過程中有沒有敏感字閃現;停下後多久完整遮蔽(metrics 的 state 欄)。
- 填回:矩陣 #4(目前只有自動測試)。

## 第 4 輪:換分頁、視窗縮放(待測 3,對應 #5、#7)
- 資料:Excel 同上。
- 換分頁:在「客戶名單」和「訂單」之間來回切 10 次,每次停 2 秒。看切換瞬間有沒有舊畫面的位置露出敏感字。
- 縮放:拖曳視窗邊緣放大、縮小各 5 次,再最大化、還原。看縮放過程中和停下後。
- 填回:矩陣 #5、#7。

## 第 5 輪:1x、不同字級(待測 4,對應 #11、#12)
- 1x:設定頁清晰度改「標準」,重跑第 2 輪流程。
- 字級:`python3 Tools/generate_test_data.py excel --font-size 9`、`--font-size 16` 各產一份,各錄靜止 + 慢捲 20 秒。
- 填回:矩陣 #11、#12。

## 第 6 輪:困難格式(待測 4,對應 #13)
- 資料:`python3 Tools/generate_test_data.py all --hard`(全形數字、O/0 混淆)。
- 做法:同第 2 輪。
- 填回:矩陣 #13。

## 第 7 輪:金額(待測 5,對應 #15)
- 資料:`python3 Tools/generate_test_data.py all --money-sensitive`。
- App:設定頁開「金額」字典。
- 檢查器:`python3 Tools/leak_checker.py <錄影檔> --fps 10 --kinds email,phone,nationalID,keyword,money --label money`
- 做法:同第 2 輪。
- 填回:矩陣 #15。

## 第 8 輪:全螢幕 / 其他桌面(對應 #14)
- 保護整個螢幕(不是單一視窗),另開桌面或全螢幕放 Excel。
- 做法:在不同桌面間切換,各停 3 秒。確認 ShareSafe 自己的視窗沒進畫面。
- 填回:矩陣 #14。

---

## 每輪記錄表(貼進報告)
| 輪次 | 設定 | 錄影長度 | 檢查格數 | 洩漏格數 | 洩漏類別 | 最長連續漏遮 | 延遲中位數 / p95 |
|---|---|---|---|---|---|---|---|

注意:換算時間時用實際 `--fps`,不要沿用「報告時間 ×3.3」的舊算法。
