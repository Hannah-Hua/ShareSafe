import Foundation

/// 【負責人 A】把每一幀的處理結果寫成 CSV,供報告畫圖。
/// 檔案位置:~/Library/Application Support/ShareSafe/metrics-<時間>.csv
/// TODO(A):加入 FPS、端到端延遲(搭配來源視窗的毫秒時鐘)、CPU/GPU 使用率。
final class MetricsLogger: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: FileHandle?
    private(set) var fileURL: URL?

    init() {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true).appendingPathComponent("ShareSafe") else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("metrics-\(stamp).csv")
        fm.createFile(atPath: url.path, contents: Data("time,seq,state,width,height,ocr_ms,total_ms,masks,note\n".utf8))
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        fileURL = url
    }

    func log(seq: UInt64, state: String, width: Int, height: Int, ocrMs: Double, totalMs: Double, masks: Int, note: String) {
        let line = String(format: "%.3f,%llu,%@,%d,%d,%.1f,%.1f,%d,\"%@\"\n",
                          Date().timeIntervalSince1970, seq, state, width, height, ocrMs, totalMs, masks,
                          note.replacingOccurrences(of: "\"", with: "'"))
        lock.lock(); defer { lock.unlock() }
        handle?.write(Data(line.utf8))
    }

    deinit { try? handle?.close() }
}
