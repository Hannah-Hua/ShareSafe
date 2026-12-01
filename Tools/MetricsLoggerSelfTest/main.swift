// MetricsLogger 的自動測試(寫到暫存資料夾,不會動到真正的 CSV)。在專案根目錄執行:
//   swiftc -O ShareSafe/Metrics/MetricsLogger.swift Tools/MetricsLoggerSelfTest/main.swift \
//     -o /tmp/metrics_selftest && /tmp/metrics_selftest
// 全部通過時結束碼為 0。

import CoreMedia
import Foundation

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sharesafe-metrics-selftest-\(getpid())")
defer { try? FileManager.default.removeItem(at: dir) }

let logger = MetricsLogger(directory: dir)
guard let url = logger.fileURL else { print("失敗:沒有建立 CSV"); exit(1) }

// 模擬:每 100 ms 輸出一幀(→ fps ≈ 10),擷取端每次前進 8 幀(→ capture_fps ≈ 80),
// 每幀在擷取後 50 ms 才寫 log(→ latency ≈ 50 ms),第 6 幀 OCR 失敗。
let rows = 20
for i in 0..<rows {
    let start = Date()
    var spin = 0.0
    while Date().timeIntervalSince(start) < 0.03 { spin += sin(spin) }    // 讓 CPU 有點事做
    let captured = CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(value: 50, timescale: 1000))
    let failed = i == 5
    logger.log(seq: UInt64(1 + i * 8), state: "frozen", width: 1720, height: 1968,
               ocrMs: 30, totalMs: failed ? 0 : 35, captureTime: captured,
               masks: failed ? 0 : 3, note: failed ? "OCR error: \"test\"" : "")
    Thread.sleep(forTimeInterval: max(0, 0.1 - Date().timeIntervalSince(start)))
}

let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
let header = lines[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
func column(_ name: String) -> Int { header.firstIndex(of: name)! }
let data = lines.dropFirst().map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }

var failures = 0
func check(_ ok: Bool, _ message: String) {
    if !ok { failures += 1 }
    print("\(ok ? "通過" : "失敗")  \(message)")
}
func values(_ name: String) -> [String] { data.map { $0[column(name)] } }
func numbers(_ name: String, rows: some Sequence<Int>) -> [Double] { rows.compactMap { Double(data[$0][column(name)]) } }
let presentedRows = (0..<rows).filter { $0 != 5 }
let steadyRows = presentedRows.filter { $0 >= 3 }

check(header.count == 14 && data.count == rows && data.allSatisfy { $0.count == 14 },
      "欄位數:標題 \(header.count) 欄,\(data.count) 行資料,每行都是 14 欄")
check(!lines.joined().lowercased().contains("nan") && !lines.joined().lowercased().contains("inf"), "沒有 NaN 或 inf")
check(values("fps")[0].isEmpty && values("cpu_pct")[0].isEmpty, "第一行的 fps、cpu_pct 是空白(資料不夠),不是 0")
check(values("fps")[5].isEmpty && values("gpu_pct")[5].isEmpty, "OCR 失敗那一行的 fps、gpu_pct 是空白")

// 最近 10 次輸出若橫跨失敗那幀(第 6~14 行),中間少了一次輸出,fps 應該明顯低於 10
let gapRows = steadyRows.filter { $0 > 5 && $0 <= 5 + 9 }
let cleanRows = steadyRows.filter { $0 < 5 || $0 > 5 + 9 }
let fpsGap = numbers("fps", rows: gapRows), fpsClean = numbers("fps", rows: cleanRows)
check(fpsClean.count == cleanRows.count && fpsClean.allSatisfy { (9.0...11.0).contains($0) },
      "沒有漏幀時 fps 接近 10:\(fpsClean.map { String(format: "%.1f", $0) }.joined(separator: " "))")
check(fpsGap.count == gapRows.count && fpsGap.allSatisfy { (7.0...9.4).contains($0) },
      "漏掉一次輸出期間 fps 變低:\(fpsGap.map { String(format: "%.1f", $0) }.joined(separator: " "))")
let captureFPS = numbers("capture_fps", rows: steadyRows)
check(captureFPS.count == steadyRows.count && captureFPS.allSatisfy { (68...92).contains($0) },
      "capture_fps 接近 80:中位數 \(String(format: "%.1f", captureFPS.sorted()[captureFPS.count / 2]))")
let latency = numbers("latency_ms", rows: 0..<rows)
check(latency.count == rows && latency.allSatisfy { (49...70).contains($0) },
      "latency_ms 接近 50:最小 \(String(format: "%.1f", latency.min()!)),最大 \(String(format: "%.1f", latency.max()!))")
let cpu = numbers("cpu_pct", rows: 1..<rows)
check(cpu.count == rows - 1 && cpu.allSatisfy { $0 > 5 && $0 < 400 },
      "cpu_pct 有合理數字:中位數 \(String(format: "%.0f", cpu.sorted()[cpu.count / 2]))%(每 100 ms 忙 30 ms,預期約 30%)")
let gpuRaw = presentedRows.map { values("gpu_pct")[$0] }
let gpu = gpuRaw.compactMap(Double.init)
check(gpuRaw.allSatisfy { $0.isEmpty || Double($0) != nil } && gpu.allSatisfy { (0...100).contains($0) },
      gpu.isEmpty ? "gpu_pct:這台電腦讀不到,全部空白" : "gpu_pct 在 0~100 之間(讀得到 \(gpu.count)/\(gpuRaw.count) 行)")
check(values("note")[5] == "\"OCR error: 'test'\"", "note 裡的雙引號有換成單引號,不會弄壞 CSV")

print(failures == 0 ? "全部通過" : "有 \(failures) 項失敗")
exit(failures == 0 ? 0 : 1)
