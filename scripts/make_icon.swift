import AppKit
import CoreGraphics
import Foundation

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let outDir = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: outDir)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func makeColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
}

func drawSquirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(in ctx: CGContext, size: CGFloat) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!

    // Apple macOS icon grid margin (~8.5% per side) + outer shadow room
    let inset = size * 0.086
    let tileRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = tileRect.width * 0.225
    let tilePath = drawSquirclePath(in: tileRect, radius: cornerRadius)

    // 1. Soft macOS drop shadow under the tile
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.036,
        color: makeColor(0, 0, 0, 0.42)
    )
    ctx.addPath(tilePath)
    ctx.setFillColor(makeColor(0.05, 0.05, 0.09, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for all interior layers
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // 2. Deep smoked-sapphire obsidian base gradient
    let baseGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.11, 0.09, 0.22),
            makeColor(0.055, 0.055, 0.115),
            makeColor(0.035, 0.04, 0.08)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        baseGrad,
        start: CGPoint(x: tileRect.minX, y: tileRect.maxY),
        end: CGPoint(x: tileRect.maxX, y: tileRect.minY),
        options: []
    )

    // 3. Subtle diagonal violet + sky-cyan ambient glows inside the obsidian body
    let violetGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.56, 0.36, 1.0, 0.26),
            makeColor(0.45, 0.25, 0.92, 0.08),
            makeColor(0.45, 0.25, 0.92, 0.0)
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    ctx.drawRadialGradient(
        violetGlow,
        startCenter: CGPoint(x: tileRect.minX + tileRect.width * 0.24, y: tileRect.maxY - tileRect.height * 0.22),
        startRadius: 0,
        endCenter: CGPoint(x: tileRect.minX + tileRect.width * 0.24, y: tileRect.maxY - tileRect.height * 0.22),
        endRadius: tileRect.width * 0.72,
        options: []
    )

    let cyanGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.24, 0.68, 1.0, 0.22),
            makeColor(0.16, 0.52, 0.95, 0.06),
            makeColor(0.16, 0.52, 0.95, 0.0)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawRadialGradient(
        cyanGlow,
        startCenter: CGPoint(x: tileRect.maxX - tileRect.width * 0.22, y: tileRect.minY + tileRect.height * 0.20),
        startRadius: 0,
        endCenter: CGPoint(x: tileRect.maxX - tileRect.width * 0.22, y: tileRect.minY + tileRect.height * 0.20),
        endRadius: tileRect.width * 0.68,
        options: []
    )

    // 4. Soft curved glass sheen near the top edge (without hard horizontal cut)
    let sheenGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(1.0, 1.0, 1.0, 0.12),
            makeColor(1.0, 1.0, 1.0, 0.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
        end: CGPoint(x: tileRect.midX, y: tileRect.midY + tileRect.height * 0.08),
        options: []
    )

    // 5. Centerpiece: Crystal Orb Aura + Luminous Ring
    let center = CGPoint(x: size * 0.5, y: size * 0.5)
    let orbRadius = tileRect.width * 0.305

    // Atmospheric orb halo
    let orbHalo = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.55, 0.44, 1.0, 0.38),
            makeColor(0.35, 0.64, 1.0, 0.18),
            makeColor(0.20, 0.35, 0.90, 0.0)
        ] as CFArray,
        locations: [0.0, 0.58, 1.0]
    )!
    ctx.drawRadialGradient(
        orbHalo,
        startCenter: center,
        startRadius: orbRadius * 0.65,
        endCenter: center,
        endRadius: orbRadius * 1.65,
        options: []
    )

    // Dark recessed crystal well inside the orb
    let orbWellRect = CGRect(
        x: center.x - orbRadius,
        y: center.y - orbRadius,
        width: orbRadius * 2,
        height: orbRadius * 2
    )
    let wellGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.08, 0.07, 0.16, 0.92),
            makeColor(0.04, 0.04, 0.09, 0.98)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.saveGState()
    ctx.addEllipse(in: orbWellRect)
    ctx.clip()
    ctx.drawRadialGradient(
        wellGrad,
        startCenter: CGPoint(x: center.x, y: center.y + orbRadius * 0.15),
        startRadius: 0,
        endCenter: center,
        endRadius: orbRadius,
        options: []
    )

    // Lower-hemisphere violet-blue plasma haze inside the crystal orb
    let innerHaze = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.58, 0.46, 1.0, 0.45),
            makeColor(0.36, 0.68, 1.0, 0.14),
            makeColor(0.20, 0.20, 0.50, 0.0)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawRadialGradient(
        innerHaze,
        startCenter: CGPoint(x: center.x, y: center.y - orbRadius * 0.42),
        startRadius: 0,
        endCenter: CGPoint(x: center.x, y: center.y - orbRadius * 0.42),
        endRadius: orbRadius * 1.15,
        options: []
    )

    // Delicate deterministic stardust specks inside the crystal orb (visible >= 64px)
    if size >= 64 {
        var seed: UInt64 = 0x52535048
        func rand() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) & 0xFFFF) / 65535.0
        }
        for _ in 0..<72 {
            let angle = rand() * .pi * 2
            let dist = sqrt(rand()) * 0.88
            let px = center.x + cos(angle) * orbRadius * dist
            let py = center.y + sin(angle) * orbRadius * dist
            // Bias specks toward the lower bowl like Crystal.metal
            let bowlBias = max(0.08, 1.0 - (py - (center.y - orbRadius)) / (orbRadius * 2))
            if rand() > bowlBias * 1.15 { continue }

            let dotSize = max(1.0, size * (0.004 + rand() * 0.006))
            let alpha = 0.25 + rand() * 0.65
            let isCyan = rand() > 0.55
            ctx.setFillColor(
                isCyan
                    ? makeColor(0.62, 0.85, 1.0, alpha)
                    : makeColor(0.84, 0.78, 1.0, alpha)
            )
            ctx.fillEllipse(in: CGRect(x: px - dotSize / 2, y: py - dotSize / 2, width: dotSize, height: dotSize))
        }
    }
    ctx.restoreGState()

    // Glowing orb rim (soft outer glow + crisp violet-cyan ring + specular core)
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: max(1.5, size * 0.032),
        color: makeColor(0.56, 0.45, 1.0, 0.85)
    )
    ctx.addEllipse(in: orbWellRect)
    ctx.setLineWidth(max(1.2, size * 0.022))
    ctx.setStrokeColor(makeColor(0.68, 0.60, 1.0, 0.92))
    ctx.strokePath()
    ctx.restoreGState()

    // Thin bright inner rim highlight (top-to-bottom violet->cyan->white)
    ctx.saveGState()
    ctx.addEllipse(in: orbWellRect)
    ctx.setLineWidth(max(0.8, size * 0.009))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rimGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(0.97, 0.96, 1.0, 0.98),
            makeColor(0.70, 0.60, 1.0, 0.95),
            makeColor(0.38, 0.78, 1.0, 0.95)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawLinearGradient(
        rimGrad,
        start: CGPoint(x: center.x, y: orbWellRect.maxY),
        end: CGPoint(x: center.x, y: orbWellRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // 6. Sculpted 5-bar voice waveform inside the orb
    let barFactors: [CGFloat] = [0.22, 0.42, 0.64, 0.42, 0.22]
    let barWidth = size * 0.036
    let gap = size * 0.024
    let totalW = CGFloat(barFactors.count) * barWidth + CGFloat(barFactors.count - 1) * gap
    let startX = center.x - totalW / 2

    for (idx, factor) in barFactors.enumerated() {
        let h = orbRadius * 2 * factor * 0.78
        let x = startX + CGFloat(idx) * (barWidth + gap)
        let barRect = CGRect(x: x, y: center.y - h / 2, width: barWidth, height: h)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -size * 0.005),
            blur: max(1.0, size * 0.014),
            color: makeColor(0.45, 0.35, 1.0, 0.55)
        )
        ctx.addPath(barPath)
        ctx.setFillColor(makeColor(1, 1, 1, 0.96))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // 7. Crisp inner glass rim around the squircle tile
    let rimRect = tileRect.insetBy(dx: max(0.5, size * 0.004), dy: max(0.5, size * 0.004))
    let rimPath = drawSquirclePath(in: rimRect, radius: cornerRadius - size * 0.004)
    ctx.saveGState()
    ctx.addPath(rimPath)
    ctx.setLineWidth(max(1.0, size * 0.008))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let borderGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            makeColor(1.0, 1.0, 1.0, 0.32),
            makeColor(1.0, 1.0, 1.0, 0.06),
            makeColor(0.45, 0.72, 1.0, 0.18)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        borderGrad,
        start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
        end: CGPoint(x: tileRect.midX, y: tileRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip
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

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    drawIcon(in: nsCtx.cgContext, size: CGFloat(size))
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

// The app bundle uses Resources/AppIcon.icns, so refresh it from the iconset.
let icnsURL = URL(fileURLWithPath: "Resources/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", outDir.path, "-o", icnsURL.path]
do {
    try iconutil.run()
    iconutil.waitUntilExit()
    if iconutil.terminationStatus == 0 {
        print("Wrote \(icnsURL.path)")
    } else {
        FileHandle.standardError.write("iconutil failed with status \(iconutil.terminationStatus)\n".data(using: .utf8)!)
        exit(1)
    }
} catch {
    FileHandle.standardError.write("iconutil failed: \(error)\n".data(using: .utf8)!)
    exit(1)
}
