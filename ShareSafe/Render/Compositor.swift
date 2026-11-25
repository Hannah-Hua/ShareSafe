import CoreImage
import CoreVideo
import Foundation

/// 【負責人 A】把「原始幀 + 遮蔽框 + 覆蓋區」在同一次繪製中合成。
/// 用不透明實心色塊,不用模糊(低半徑模糊有被還原的風險)。
final class Compositor: @unchecked Sendable {
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// TODO(A):目前 createCGImage 會經過 CPU;效能不夠時改成 MTKView + Metal 直接繪製。
    func render(buffer: CVPixelBuffer, masks: [CGRect], covers: [CGRect]) -> CGImage? {
        var image = CIImage(cvPixelBuffer: buffer)
        let extent = image.extent
        for r in masks + covers {
            // 像素左上角原點 → CoreImage 左下角原點
            let ci = CGRect(x: r.minX, y: extent.height - r.maxY, width: r.width, height: r.height)
                .intersection(extent)
            if ci.isNull || ci.isEmpty { continue }
            image = CIImage(color: .black).cropped(to: ci).composited(over: image)
        }
        return context.createCGImage(image, from: extent)
    }
}
