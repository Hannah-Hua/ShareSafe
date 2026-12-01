import CoreImage
import CoreVideo
import Foundation

/// 【負責人 A】把「原始幀 + 遮蔽框 + 覆蓋區」在同一次繪製中合成。
/// 不用一般模糊(低半徑模糊有被還原的風險),也不用半透明白框(底下的字還看得到)。
final class Compositor: @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false])

    enum MaskStyle {
        /// 實心黑塊
        case solid
        /// 霧面:框內換成該區平均色再疊白,框裡只剩一個顏色,不留任何字形資訊
        case frosted(whiteness: CGFloat)
    }

    /// 只套用在 masks;covers(尚未驗證的區域)一律實心黑,維持 fail-closed 的明顯提示
    var maskStyle: MaskStyle = .frosted(whiteness: 0.6)
    /// 依實際像素把遮蔽框縮到剛好蓋住字(MaskRefiner)
    var refineMasks = true

    /// 不改 Metal:實測(Tools/CompositorBenchmark)2x、200 個框也只要約 15 ms,OCR 每幀 240~610 ms 才是瓶頸。
    func render(buffer: CVPixelBuffer, masks: [CGRect], covers: [CGRect]) -> CGImage? {
        let frame = CIImage(cvPixelBuffer: buffer)
        let extent = frame.extent
        // 像素左上角原點 → CoreImage 左下角原點
        func toCI(_ r: CGRect) -> CGRect? {
            let ci = CGRect(x: r.minX, y: extent.height - r.maxY, width: r.width, height: r.height)
                .intersection(extent)
            return ci.isNull || ci.isEmpty ? nil : ci
        }
        let maskRects = refineMasks ? masks.map { MaskRefiner.refine($0, in: buffer) } : masks
        var blocks: [CIImage] = maskRects.compactMap(toCI).map { ci in
            switch maskStyle {
            case .solid:
                return CIImage(color: .black).cropped(to: ci)
            case .frosted(let whiteness):
                let average = frame.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: ci)])
                    .clampedToExtent().cropped(to: ci)
                return CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: whiteness)).cropped(to: ci)
                    .composited(over: average)
            }
        }
        blocks += covers.compactMap(toCI).map { CIImage(color: .black).cropped(to: $0) }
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
