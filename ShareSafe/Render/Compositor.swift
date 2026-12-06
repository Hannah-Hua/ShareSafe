import CoreImage
import CoreVideo
import Foundation

/// 【負責人 A】把「原始幀 + 遮蔽框 + 覆蓋區」在同一次繪製中合成。
/// 不用一般模糊(低半徑模糊有被還原的風險),也不用半透明白框(底下的字還看得到)。
final class Compositor: @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 霧面圖層:與畫面同大的透明圖,每個框填上它周圍的背景色。取不到背景色時填黑(寧可醒目也不能露字)
    private static func frostedLayer(masks: [CGRect], buffer: CVPixelBuffer, size: CGSize, whiteness: CGFloat) -> CIImage? {
        guard !masks.isEmpty,
              let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        for r in masks {
            // 像素左上角原點 → CoreGraphics 左下角原點
            let rect = CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height).intersection(bounds)
            guard !rect.isNull, !rect.isEmpty else { continue }
            if let bg = MaskRefiner.backgroundColor(around: r, in: buffer) {
                ctx.setFillColor(CGColor(colorSpace: sRGB, components: [bg.r, bg.g, bg.b, 1])!)
            } else {
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            }
            ctx.fill(rect)
            if whiteness > 0 {
                ctx.setFillColor(CGColor(gray: 1, alpha: whiteness))
                ctx.fill(rect)
            }
        }
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }

    enum MaskStyle {
        /// 實心黑塊
        case solid
        /// 霧面:用框外一圈的背景色把框填滿,和背景融在一起;框裡只剩一個顏色,不留任何字形資訊。
        /// whiteness > 0 時再疊一層白(0 = 完全等於背景色)
        case frosted(whiteness: CGFloat)
    }

    /// 只套用在 masks;covers(尚未驗證的區域)一律實心黑,維持 fail-closed 的明顯提示
    var maskStyle: MaskStyle = .frosted(whiteness: 0)
    /// 依實際像素把遮蔽框縮到剛好蓋住字(MaskRefiner)
    var refineMasks = true

    /// 不改 Metal:實測(Tools/CompositorBenchmark)2x、200 個框也只要約 15 ms,OCR 每幀 240~610 ms 才是瓶頸。
    /// fixed:使用者手動框的固定遮蔽區。和 masks 用同一種遮法(霧面 / 黑色色塊),但不精修(整塊都要遮住)
    func render(buffer: CVPixelBuffer, masks: [CGRect], covers: [CGRect], fixed: [CGRect] = []) -> CGImage? {
        let frame = CIImage(cvPixelBuffer: buffer)
        let extent = frame.extent
        // 像素左上角原點 → CoreImage 左下角原點
        func toCI(_ r: CGRect) -> CGRect? {
            let ci = CGRect(x: r.minX, y: extent.height - r.maxY, width: r.width, height: r.height)
                .intersection(extent)
            return ci.isNull || ci.isEmpty ? nil : ci
        }
        let maskRects = (refineMasks ? masks.map { MaskRefiner.refine($0, in: buffer) } : masks) + fixed
        var blocks: [CIImage]
        switch maskStyle {
        case .solid:
            blocks = maskRects.compactMap(toCI).map { CIImage(color: .black).cropped(to: $0) }
        case .frosted(let whiteness):
            // 每個框顏色都不同時,一個框一個 CIImage 在框很多(約 200 個)時會突然變慢;
            // 改成在同一張透明圖層上用 CoreGraphics 填好所有框,再整張疊上去一次
            blocks = Self.frostedLayer(masks: maskRects, buffer: buffer, size: extent.size, whiteness: whiteness)
                .map { [$0] } ?? []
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
