import CoreMedia
import Foundation
import IOKit

/// 【負責人 A】把每一幀的處理結果寫成 CSV,供報告畫圖。
/// 檔案位置:~/Library/Application Support/ShareSafe/metrics-<時間>.csv
/// 算不出來的值(前幾幀的 fps、讀不到的 GPU)寫空白,不寫 0。
final class MetricsLogger: @unchecked Sendable {
    private static let header =
        "time,seq,state,width,height,ocr_ms,total_ms,latency_ms,fps,capture_fps,cpu_pct,gpu_pct,masks,note\n"
    private static let fpsWindow = 10

    private let lock = NSLock()
    private var handle: FileHandle?
    private(set) var fileURL: URL?

    /// 最近幾次成功輸出的 (host 時間, seq),用來算 fps
    private var recent: [(time: Double, seq: UInt64)] = []
    private var lastCPU: (wall: Double, cpu: Double)?

    init(directory: URL? = nil) {
        let fm = FileManager.default
        guard let dir = directory ?? (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true))?.appendingPathComponent("ShareSafe")
        else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = dir.appendingPathComponent("metrics-\(stamp).csv")
        fm.createFile(atPath: url.path, contents: Data(Self.header.utf8))
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        fileURL = url
    }

    /// totalMs 為 0 代表這幀沒有輸出(OCR 失敗),不列入 fps,也不讀 GPU。
    /// captureTime 是 ScreenCaptureKit 的擷取時間(host 時鐘)。
    func log(seq: UInt64, state: String, width: Int, height: Int, ocrMs: Double, totalMs: Double,
             captureTime: CMTime, masks: Int, note: String) {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let latency = captureTime.isValid ? CMTimeGetSeconds(CMTimeSubtract(now, captureTime)) * 1000 : nil
        let presented = totalMs > 0
        let gpu = presented ? Self.systemGPUUtilization() : nil

        lock.lock(); defer { lock.unlock() }

        var fps: Double?, captureFPS: Double?
        if presented {
            recent.append((CMTimeGetSeconds(now), seq))
            if recent.count > Self.fpsWindow { recent.removeFirst() }
            if let first = recent.first, let last = recent.last, recent.count >= 2, last.time > first.time {
                let dt = last.time - first.time
                fps = Double(recent.count - 1) / dt
                captureFPS = Double(last.seq - first.seq) / dt
            }
        }

        let wall = CMTimeGetSeconds(now), cpu = Self.processCPUSeconds()
        var cpuPct: Double?
        if let prev = lastCPU, wall > prev.wall { cpuPct = (cpu - prev.cpu) / (wall - prev.wall) * 100 }
        lastCPU = (wall, cpu)

        let fields = [
            String(format: "%.3f", Date().timeIntervalSince1970), String(seq), state, String(width), String(height),
            String(format: "%.1f", ocrMs), String(format: "%.1f", totalMs),
            Self.format(latency), Self.format(fps, digits: 2), Self.format(captureFPS, digits: 2),
            Self.format(cpuPct), Self.format(gpu), String(masks),
            "\"\(note.replacingOccurrences(of: "\"", with: "'"))\"",
        ]
        handle?.write(Data((fields.joined(separator: ",") + "\n").utf8))
    }

    deinit { try? handle?.close() }

    private static func format(_ value: Double?, digits: Int = 1) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(digits)f", value)
    }

    /// 這個程式到目前為止用掉的 CPU 時間(user + system,秒)
    private static func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// 整台電腦的 GPU 使用率(%)。macOS 沒有公開 API 能查單一程式的 GPU 用量。
    private static func systemGPUUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: Double?
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                                                        kCFAllocatorDefault, 0)?.takeRetainedValue()
            if let util = (stats as? [String: Any])?["Device Utilization %"] as? NSNumber {
                result = max(result ?? 0, util.doubleValue)
            }
        }
        return result
    }
}
