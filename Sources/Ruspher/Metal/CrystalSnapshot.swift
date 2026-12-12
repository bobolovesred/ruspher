import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

/// Headless visual diagnostic:
///   Ruspher --snapshot /tmp/orb.png recording 3 0.35
enum CrystalSnapshot {
    static func run(path: String, modeName: String, seconds: Double, level: Float) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw CrystalRenderError.unsupportedDevice
        }

        let renderer = try CrystalRenderer(device: device)
        let mode = CrystalMode(rawValue: modeName) ?? .recording
        renderer.setMode(mode)
        renderer.setActive(true)
        renderer.beginSession()
        renderer.setLevel(level)

        let viewport = CGSize(width: 128, height: 128)
        let drawableSize = CGSize(width: 256, height: 256)
        let frames = max(1, Int((seconds * 60).rounded()))
        let dt: Float = 1.0 / 60.0
        for _ in 0..<frames {
            renderer.advance(dt: dt)
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: Int(drawableSize.width),
            height: Int(drawableSize.height),
            mipmapped: false
        )
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor) else {
            throw CrystalRenderError.bufferAllocation
        }

        guard let commandBuffer = renderer.renderOffscreen(
            target: target,
            viewport: viewport,
            drawableSize: drawableSize,
            dpr: 2
        ) else {
            throw CrystalRenderError.unsupportedDevice
        }

        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error {
            throw error
        }

        let width = target.width
        let height = target.height
        let bytesPerRow = width * 4
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        target.getBytes(
            &bgra,
            bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0
        )

        // Flatten premultiplied BGRA over a dark background so the PNG is easy
        // to inspect without a compositor.
        let background = (r: 0.055, g: 0.055, b: 0.07)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for pixel in 0..<(width * height) {
            let source = pixel * 4
            let destination = source
            let alpha = Double(bgra[source + 3]) / 255
            let b = Double(bgra[source]) + background.b * (1 - alpha)
            let g = Double(bgra[source + 1]) + background.g * (1 - alpha)
            let r = Double(bgra[source + 2]) + background.r * (1 - alpha)
            rgba[destination] = UInt8(min(255, max(0, r.rounded())))
            rgba[destination + 1] = UInt8(min(255, max(0, g.rounded())))
            rgba[destination + 2] = UInt8(min(255, max(0, b.rounded())))
            rgba[destination + 3] = 255
        }

        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        )
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw CrystalRenderError.bufferAllocation
        }

        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CrystalRenderError.bufferAllocation
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CrystalRenderError.bufferAllocation
        }

        FileHandle.standardError.write(
            "Ruspher: snapshot \(width)x\(height) \(mode.rawValue) t=\(String(format: "%.2f", seconds))s level=\(String(format: "%.2f", level)) -> \(path)\n"
                .data(using: .utf8)!
        )
    }
}
