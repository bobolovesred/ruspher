import AppKit
import Foundation

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let outDir = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: outDir)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func drawIcon(size: CGFloat) {
    let inset = size * 0.055
    let bgRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = size * 0.225
    let path = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.13, green: 0.10, blue: 0.36, alpha: 1.0),
        NSColor(calibratedRed: 0.38, green: 0.16, blue: 0.60, alpha: 1.0),
        NSColor(calibratedRed: 0.10, green: 0.55, blue: 0.88, alpha: 1.0)
    ])!
    gradient.draw(in: path, angle: -58)

    NSColor.white.withAlphaComponent(0.14).setStroke()
    path.lineWidth = max(1, size * 0.012)
    path.stroke()

    // Soft top highlight
    let highlightRect = CGRect(x: inset, y: size * 0.52, width: size - inset * 2, height: size * 0.43)
    let highlight = NSBezierPath(roundedRect: highlightRect, xRadius: radius * 0.8, yRadius: radius * 0.8)
    NSColor.white.withAlphaComponent(0.06).setFill()
    highlight.fill()

    // Waveform
    let heights: [CGFloat] = [0.20, 0.36, 0.58, 0.78, 0.58, 0.36, 0.20]
    let barCount = heights.count
    let barWidth = size * 0.058
    let gap = size * 0.032
    let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap
    let startX = (size - totalWidth) / 2
    let centerY = size * 0.50

    for (index, factor) in heights.enumerated() {
        let height = size * factor
        let x = startX + CGFloat(index) * (barWidth + gap)
        let barRect = CGRect(x: x, y: centerY - height / 2, width: barWidth, height: height)
        let bar = NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2)
        NSColor.white.withAlphaComponent(0.97).setFill()
        bar.fill()
    }
}

func writePNG(size: Int, name: String) {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawIcon(size: CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: outDir.appendingPathComponent(name))
}

let mapping: [Int: [String]] = [
    16: ["icon_16x16.png"],
    32: ["icon_16x16@2x.png", "icon_32x32.png"],
    64: ["icon_32x32@2x.png"],
    128: ["icon_128x128.png"],
    256: ["icon_128x128@2x.png", "icon_256x256.png"],
    512: ["icon_256x256@2x.png", "icon_512x512.png"],
    1024: ["icon_512x512@2x.png"]
]

for size in sizes {
    for name in mapping[size] ?? [] {
        writePNG(size: size, name: name)
    }
}

print("Wrote \(outDir.path)")
