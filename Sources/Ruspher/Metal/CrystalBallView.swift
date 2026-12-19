import AppKit
import Metal
import MetalKit
import QuartzCore
import SwiftUI

/// SwiftUI bridge for the native Metal CrystalizedBall renderer.
struct CrystalBallView: NSViewRepresentable {
    var level: Float
    var mode: CrystalMode
    var active: Bool
    var accentHex: UInt32 = 0x9675FF

    final class Coordinator {
        var mode: CrystalMode?
        var active: Bool?
        var accentHex: UInt32?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        guard let device = MTLCreateSystemDefaultDevice() else {
            Log.write("metal: no system device available")
            return NSView()
        }

        do {
            let view = try CrystalMTKView(device: device)
            view.renderer.setRecordingAccent(accentHex)
            view.setMode(mode)
            view.renderer.setLevel(level)
            context.coordinator.mode = mode
            context.coordinator.active = active
            context.coordinator.accentHex = accentHex
            if active {
                view.setActive(true)
            }
            return view
        } catch {
            Log.write("metal: renderer init failed: \(error.localizedDescription)")
            return NSView()
        }
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? CrystalMTKView else { return }

        view.renderer.setLevel(level)

        if context.coordinator.accentHex != accentHex {
            context.coordinator.accentHex = accentHex
            view.renderer.setRecordingAccent(accentHex)
        }

        if context.coordinator.mode != mode {
            context.coordinator.mode = mode
            view.setMode(mode)
        }

        if context.coordinator.active != active {
            context.coordinator.active = active
            view.setActive(active)
        } else if active, view.isPaused, !view.renderer.reducedMotion {
            view.renderer.resume()
            view.isPaused = false
        }
    }
}

final class CrystalMTKView: MTKView {
    let renderer: CrystalRenderer

    private(set) var isActive = false
    private var pauseWork: DispatchWorkItem?

    init(device: MTLDevice) throws {
        self.renderer = try CrystalRenderer(device: device)
        super.init(frame: .zero, device: device)

        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        autoResizeDrawable = false
        preferredFramesPerSecond = 60
        enableSetNeedsDisplay = false
        presentsWithTransaction = false
        isPaused = true
        delegate = renderer

        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        if let metalLayer = layer as? CAMetalLayer {
            metalLayer.isOpaque = false
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        }
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
    }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        pauseWork?.cancel()
        pauseWork = nil

        if active {
            if drawableSize.width <= 0 || drawableSize.height <= 0 {
                updateDrawableSize()
            }
            renderer.setActive(true)
            renderer.beginSession()
            isPaused = false
        } else {
            renderer.setActive(false)
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isActive else { return }
                self.isPaused = true
            }
            pauseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    func setMode(_ mode: CrystalMode) {
        renderer.setMode(mode)
        // Reduced-motion mode renders a single frame and pauses; let a mode
        // change repaint it without replaying the intro.
        if isActive, isPaused {
            renderer.resume()
            isPaused = false
        }
    }

    private func updateDrawableSize() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let budget = sqrt(4_500_000.0 / Double(bounds.width * bounds.height))
        let dpr = max(1.0, min(Double(scale), min(2.0, budget)))
        let size = CGSize(
            width: (bounds.width * dpr).rounded(),
            height: (bounds.height * dpr).rounded()
        )
        if drawableSize != size {
            drawableSize = size
        }
    }

    deinit {
        pauseWork?.cancel()
        renderer.setActive(false)
    }
}
