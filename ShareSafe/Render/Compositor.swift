import CoreImage
import CoreVideo
import Foundation

/// 【負責人 A】把「原始幀 + 遮蔽框 + 覆蓋區」在同一次繪製中合成。
/// 用不透明實心色塊,不用模糊(低半徑模糊有被還原的風險)。
final class Compositor: @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// 不改 Metal:實測(Tools/CompositorBenchmark)2x、200 個框也只要約 15 ms,OCR 每幀 240~610 ms 才是瓶頸。
    func render(buffer: CVPixelBuffer, masks: [CGRect], covers: [CGRect]) -> CGImage? {
        let frame = CIImage(cvPixelBuffer: buffer)
        let extent = frame.extent
        var blocks: [CIImage] = (masks + covers).compactMap { r in
            // 像素左上角原點 → CoreImage 左下角原點
            let ci = CGRect(x: r.minX, y: extent.height - r.maxY, width: r.width, height: r.height)
                .intersection(extent)
            return ci.isNull || ci.isEmpty ? nil : CIImage(color: .black).cropped(to: ci)
        }
        // 兩兩合併成一棵平衡樹,深度 log2(n);一個接一個串成長鏈時,框一多 CoreImage 會慢很多
        while blocks.count > 1 {
            blocks = stride(from: 0, to: blocks.count, by: 2).map { i in
                i + 1 < blocks.count ? blocks[i].composited(over: blocks[i + 1]) : blocks[i]
            }
        }
        let image = blocks.first.map { $0.composited(over: frame) } ?? frame
        return context.createCGImage(image, from: extent)
    }
}
