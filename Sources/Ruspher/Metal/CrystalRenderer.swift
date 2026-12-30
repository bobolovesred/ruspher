import AppKit
import Foundation
import Metal
import MetalKit
import QuartzCore
import simd

// MARK: - GPU uniform layouts (must match Crystal.metal)

struct CrystalFieldUniforms {
    var center: SIMD2<Float> = .zero
    var viewport: SIMD2<Float> = .zero
    var drawable: SIMD2<Float> = .zero
    var radius: Float = 0
    var dpr: Float = 2
    var line: Float = 0.6
    var time: Float = 0
    var frame: Float = 0
    var bins: Float = 240
    var strands: Float = 6
    var crackle: Float = 0.9
    var flares: Float = 0.6
    var glow: Float = 0.9
    var haze: Float = 0.7
    var fill: Float = 0.5
    var presence: Float = 0
    var unfold: Float = 0
    var bloom: Float = 0
    var inside: Float = 0
    var encode: Float = 1
    var rim: SIMD3<Float> = .zero
    var rimHot: SIMD3<Float> = .zero
    var rimMid: SIMD3<Float> = .zero
    var rimDeep: SIMD3<Float> = .zero
    var spark: SIMD3<Float> = .zero
    var sparkGlow: SIMD3<Float> = .zero
    var hazeColor: SIMD3<Float> = .zero
    var edgeColor: SIMD3<Float> = .zero
    var heat: SIMD4<Float> = .zero
}

struct CrystalDustUniforms {
    var dustTime: Float = 0
    var turn: SIMD2<Float> = .zero
    var motion: Float = 0
    var fill: Float = 0.5
    var radius: Float = 0
    var dpr: Float = 2
    var depth: Float = 0.6
    var twinkle: Float = 0.5
    var pointScale: Float = 1
    var reveal: Float = 0
    var encode: Float = 1
    var shape: Float = 0
    var viewport: SIMD2<Float> = .zero
    var rimTone: SIMD3<Float> = .zero
}

struct CrystalCompositeUniforms {
    var light: Float = 0
    var decode: Float = 1
}

// MARK: - Errors

enum CrystalRenderError: LocalizedError {
    case shaderSourceNotFound
    case missingFunction(String)
    case bufferAllocation
    case unsupportedDevice

    var errorDescription: String? {
        switch self {
        case .shaderSourceNotFound:
            return "Crystal.metal not found"
        case .missingFunction(let name):
            return "Metal shader function '\(name)' not found"
        case .bufferAllocation:
            return "Metal buffer allocation failed"
        case .unsupportedDevice:
            return "Metal device is unavailable"
        }
    }
}

// MARK: - Renderer

final class CrystalRenderer: NSObject, MTKViewDelegate {
    private struct Arc {
        var start: Float
        var span: Float
        var curl: Float
        var life: Float
        var duration: Float
        var drift: Float
        var strength: Float
    }

    let device: MTLDevice

    private let commandQueue: MTLCommandQueue
    private let fieldPipeline: MTLRenderPipelineState
    private let dustPipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState

    private let strandBuffers: [MTLBuffer]
    private var particleBuffer: MTLBuffer
    private var particleCount: Int
    private var toneBuffer: MTLBuffer
    private let arcBuffer: MTLBuffer

    private var settings = CrystalSettings.recording
    private var palette = CrystalPalette.make(for: CrystalSettings.recording.color)
    private var recordingAccentHex: UInt32 = 0x9675FF
    private(set) var mode: CrystalMode = .recording
    private(set) var active = false

    private var latestLevel: Float = 0
    private let levelLock = NSLock()

    private var lastTime: CFTimeInterval = 0
    private var rimTime: Float = 0
    private var dustTime: Float = 0
    private var swayClock: Float = 0
    private var introClock: Float = 0
    private var surge: Float = 0
    private var arcs: [Arc] = []
    private var arcRNG = CrystalRNG(seed: 913)
    private var nextArc: Float = 0.3

    private var sceneTexture: MTLTexture?
    private var sceneSize = MTLSize(width: 0, height: 0, depth: 1)

    let reducedMotion: Bool

    // MARK: Init

    init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else {
            throw CrystalRenderError.unsupportedDevice
        }
        self.commandQueue = queue
        self.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let started = CACurrentMediaTime()
        let library: MTLLibrary
        if let metallibURL = Bundle.main.url(forResource: "Crystal", withExtension: "metallib", subdirectory: "Shaders")
            ?? Bundle.main.url(forResource: "Crystal", withExtension: "metallib"),
           let precompiled = try? device.makeLibrary(URL: metallibURL) {
            library = precompiled
            Log.write("metal: loaded precompiled Crystal.metallib")
        } else {
            let source = try CrystalShaderSource.load()
            let options = MTLCompileOptions()
            options.languageVersion = .version3_0
            options.fastMathEnabled = true
            library = try device.makeLibrary(source: source, options: options)
        }

        self.fieldPipeline = try Self.makePipeline(
            device: device,
            library: library,
            vertex: "fullscreenVertex",
            fragment: "fieldFragment",
            pixelFormat: .rgba16Float,
            additive: true
        )
        self.dustPipeline = try Self.makePipeline(
            device: device,
            library: library,
            vertex: "dustVertex",
            fragment: "dustFragment",
            pixelFormat: .rgba16Float,
            additive: true
        )
        self.compositePipeline = try Self.makePipeline(
            device: device,
            library: library,
            vertex: "fullscreenVertex",
            fragment: "compositeFragment",
            pixelFormat: .bgra8Unorm,
            additive: false
        )

        let strands = CrystalSimulation.strands()
        self.strandBuffers = [
            try Self.makeBuffer(device: device, values: strands.harmonics),
            try Self.makeBuffer(device: device, values: strands.rates),
            try Self.makeBuffer(device: device, values: strands.phases),
            try Self.makeBuffer(device: device, values: strands.flareHarmonics),
            try Self.makeBuffer(device: device, values: strands.flareRates),
            try Self.makeBuffer(device: device, values: strands.flarePhases)
        ]

        let initialSettings = CrystalSettings.recording
        let initialPalette = CrystalPalette.make(for: initialSettings.color)
        let initialParticles = CrystalSimulation.dust(count: initialSettings.particleCount)

        self.particleBuffer = try Self.makeParticleBuffer(device: device, particles: initialParticles)
        self.particleCount = initialParticles.count
        self.toneBuffer = try Self.makeBuffer(device: device, values: initialPalette.tones)
        self.arcBuffer = try Self.makeBuffer(
            device: device,
            values: [SIMD4<Float>](repeating: .zero, count: 4)
        )

        super.init()

        assert(MemoryLayout<CrystalFieldUniforms>.stride == 240)
        assert(MemoryLayout<CrystalDustUniforms>.stride == 80)
        assert(MemoryLayout<CrystalDustParticle>.stride == 32)

        Log.write(String(
            format: "metal: pipelines ready in %.0f ms · %d dust particles · strides %d/%d/%d",
            (CACurrentMediaTime() - started) * 1000,
            initialParticles.count,
            MemoryLayout<CrystalFieldUniforms>.stride,
            MemoryLayout<CrystalDustUniforms>.stride,
            MemoryLayout<CrystalDustParticle>.stride
        ))
    }

    // MARK: Session

    func setActive(_ active: Bool) {
        self.active = active
        if !active {
            lastTime = 0
        }
    }

    func beginSession() {
        lastTime = 0
        introClock = reducedMotion ? 1 : 0.18
        surge = 0
        arcs.removeAll(keepingCapacity: true)
        nextArc = 0.2
    }

    /// Resume after a mode change without replaying the intro.
    func resume() {
        lastTime = 0
    }

    func setLevel(_ level: Float) {
        levelLock.lock()
        latestLevel = min(1, max(0, level))
        levelLock.unlock()
    }

    func setRecordingAccent(_ hex: UInt32) {
        guard hex != recordingAccentHex else { return }
        recordingAccentHex = hex
        if mode == .recording {
            settings.color = CrystalColor.hex(hex)
            palette = CrystalPalette.make(for: settings.color)
            updateToneBuffer()
        }
    }

    func setMode(_ mode: CrystalMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        settings = CrystalSettings.forMode(mode)
        if mode == .recording {
            settings.color = CrystalColor.hex(recordingAccentHex)
        }
        palette = CrystalPalette.make(for: settings.color)
        updateToneBuffer()
        rebuildParticlesIfNeeded()
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // The scene target is re-created lazily in encode().
    }

    func draw(in view: MTKView) {
        guard active else { return }
        guard view.bounds.width > 0, view.bounds.height > 0 else { return }
        guard view.drawableSize.width > 0, view.drawableSize.height > 0 else { return }

        let now = CACurrentMediaTime()
        let dt: Float
        if lastTime == 0 {
            dt = 1.0 / 60.0
        } else {
            dt = Float(min(0.05, max(1.0 / 240.0, now - lastTime)))
        }
        lastTime = now
        advance(dt: dt)

        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let viewport = view.bounds.size
        let drawableSize = view.drawableSize
        let dpr = Float(drawableSize.width / max(viewport.width, 1))

        guard encode(
            commandBuffer: commandBuffer,
            target: drawable.texture,
            viewport: viewport,
            drawableSize: drawableSize,
            dpr: dpr
        ) else {
            return
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()

        if reducedMotion {
            view.isPaused = true
        }
    }

    // MARK: Simulation

    private func currentLevel() -> Float {
        levelLock.lock()
        defer { levelLock.unlock() }
        return latestLevel
    }

    func advance(dt: Float) {
        guard dt > 0 else { return }

        let target = mode == .recording ? currentLevel() : 0
        if target > surge {
            let attack = 1 - exp(-dt / 0.045)
            surge += (target - surge) * attack
        } else {
            let release = 1 - exp(-dt / 0.15)
            surge += (target - surge) * release
        }

        if reducedMotion {
            introClock = 1
            arcs.removeAll(keepingCapacity: true)
            return
        }

        introClock = min(1, introClock + dt / 2.2)

        let pace = 1 + surge * 2.2
        let step = dt * settings.speed * 2 * pace
        rimTime += step
        dustTime += dt * settings.dustSpeed * (1 + surge * 3.2)
        swayClock += dt * settings.dustSpeed * (1 + surge * 2.0)

        let crackleNow = min(2.0, max(0, settings.crackle + surge * 1.4))
        if settings.sparks > 0.01, introClock > 0.55 {
            nextArc -= step * (settings.sparks + surge * 1.1) * 2 * (0.6 + crackleNow * 0.6)
            if nextArc <= 0 {
                // The WebGL component's heat-driven branch is inert here
                // (interactive is false); consume its random value to keep
                // the same deterministic sequence.
                _ = arcRNG.next()
                let branch = arcRNG.next()
                let offset = arcRNG.next()
                let angle: Float = branch < 0.7
                    ? Float.pi / 2 + Float(offset - 0.5) * 1.5
                    : Float(offset) * 2 * Float.pi
                spawnArc(angle: angle, strength: 0.65 + surge * 1.1)
                nextArc = max(0.06, 0.16 + Float(arcRNG.next()) * 0.50 - surge * 0.14)
            }
        }

        for index in arcs.indices.reversed() {
            arcs[index].life += step
            arcs[index].start += arcs[index].drift * step
            if arcs[index].life >= arcs[index].duration {
                arcs.remove(at: index)
            }
        }
    }

    private func spawnArc(angle: Float, strength: Float) {
        guard arcs.count < 4 else { return }
        let spanMagnitude = Float(0.05 + arcRNG.next() * 0.07)
        let spanSign: Float = arcRNG.next() < 0.5 ? -1 : 1
        let span = spanMagnitude * spanSign
        let curl = Float(0.02 + arcRNG.next() * 0.04)
        let duration = Float(0.2 + arcRNG.next() * 0.2)
        let drift = Float((arcRNG.next() - 0.5) * 0.3)
        arcs.append(Arc(
            start: angle,
            span: span,
            curl: curl,
            life: 0,
            duration: duration,
            drift: drift,
            strength: strength
        ))
    }

    // MARK: Encoding

    @discardableResult
    func encode(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        viewport: CGSize,
        drawableSize: CGSize,
        dpr: Float
    ) -> Bool {
        guard let scene = ensureSceneTexture(size: drawableSize) else { return false }
        let width = Float(viewport.width)
        let height = Float(viewport.height)
        // Keep the contour nearly fixed while speaking; louder input should add
        // brightness, not push the glow into the viewport/clip edge.
        let voiceScale: Float = mode == .recording ? (1 + surge * 0.08) : 1
        let radius = max(8, settings.size * min(width, height) / 2 * voiceScale)
        let center = SIMD2<Float>(width / 2, height / 2)

        let presence = CrystalSimulation.easeOut(CrystalSimulation.smooth(0, 0.42, introClock))
        let unfold = CrystalSimulation.easeOut(CrystalSimulation.smooth(0, 0.32, introClock))
        let charge = sin(Float.pi * CrystalSimulation.smooth(0.22, 0.78, introClock)) * 0.35

        var field = CrystalFieldUniforms()
        field.center = center
        field.viewport = SIMD2<Float>(width, height)
        field.drawable = SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height))
        field.radius = radius
        field.dpr = dpr
        field.line = max(0.6, radius * 0.0035)
        field.time = rimTime
        let frameValue = floor(rimTime * 24)
        field.frame = frameValue.truncatingRemainder(dividingBy: 100_000)
        field.bins = min(900, max(240, (Float.pi * 2 * radius / 2.6).rounded()))
        field.strands = Float(settings.strands)
        field.crackle = min(1.35, max(0, settings.crackle) + surge * 1.10 + charge)
        field.flares = min(1.15, max(0, settings.flares) + surge * 0.85)
        field.glow = min(2.4, max(0, settings.glow) * (1 + surge * 2.10 + charge))
        field.haze = min(2.2, max(0, settings.haze) * (1 + surge * 1.00))
        field.fill = min(1, max(0, settings.fill))
        field.presence = presence
        field.unfold = unfold
        field.bloom = presence * presence
        field.inside = CrystalSimulation.smooth(0.2, 0.95, introClock)
        field.encode = 1
        field.rim = palette.rim
        field.rimHot = palette.rimHot
        field.rimMid = palette.rimMid
        field.rimDeep = palette.rimDeep
        field.spark = palette.spark
        field.sparkGlow = palette.sparkGlow
        field.hazeColor = palette.haze
        field.edgeColor = palette.edge
        field.heat = .zero

        var dust = CrystalDustUniforms()
        dust.dustTime = dustTime
        let swing = min(1, max(0, settings.sway))
        dust.turn = SIMD2<Float>(
            swing * 0.42 * sin(swayClock * 0.23),
            swing * 0.12 * sin(swayClock * 0.17 + 1.3)
        )
        dust.motion = Float(settings.motion)
        dust.fill = min(1, max(0, settings.fill))
        dust.radius = radius
        dust.dpr = dpr
        dust.depth = min(1, max(0, settings.depth))
        dust.twinkle = min(1, max(0, settings.twinkle))
        dust.pointScale = max(0.52, min(1.35, radius / 92)) * (1 + surge * 0.55)
        dust.reveal = CrystalSimulation.smooth(0.18, 1, introClock)
        dust.encode = 1
        dust.shape = Float(settings.shape)
        dust.viewport = SIMD2<Float>(width, height)
        dust.rimTone = palette.rim

        updateArcBuffer()

        let scenePass = MTLRenderPassDescriptor()
        scenePass.colorAttachments[0].texture = scene
        scenePass.colorAttachments[0].loadAction = .clear
        scenePass.colorAttachments[0].storeAction = .store
        scenePass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

        guard let sceneEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: scenePass) else {
            return false
        }

        sceneEncoder.setRenderPipelineState(fieldPipeline)
        sceneEncoder.setFragmentBytes(&field, length: MemoryLayout<CrystalFieldUniforms>.stride, index: 0)
        sceneEncoder.setFragmentBuffer(strandBuffers[0], offset: 0, index: 1)
        sceneEncoder.setFragmentBuffer(strandBuffers[1], offset: 0, index: 2)
        sceneEncoder.setFragmentBuffer(strandBuffers[2], offset: 0, index: 3)
        sceneEncoder.setFragmentBuffer(strandBuffers[3], offset: 0, index: 4)
        sceneEncoder.setFragmentBuffer(strandBuffers[4], offset: 0, index: 5)
        sceneEncoder.setFragmentBuffer(strandBuffers[5], offset: 0, index: 6)
        sceneEncoder.setFragmentBuffer(arcBuffer, offset: 0, index: 7)
        sceneEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        if particleCount > 0 {
            sceneEncoder.setRenderPipelineState(dustPipeline)
            sceneEncoder.setVertexBytes(&dust, length: MemoryLayout<CrystalDustUniforms>.stride, index: 0)
            sceneEncoder.setVertexBuffer(particleBuffer, offset: 0, index: 1)
            sceneEncoder.setVertexBuffer(toneBuffer, offset: 0, index: 2)
            sceneEncoder.setFragmentBytes(&dust, length: MemoryLayout<CrystalDustUniforms>.stride, index: 0)
            sceneEncoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: particleCount)
        }
        sceneEncoder.endEncoding()

        let compositePass = MTLRenderPassDescriptor()
        compositePass.colorAttachments[0].texture = target
        compositePass.colorAttachments[0].loadAction = .clear
        compositePass.colorAttachments[0].storeAction = .store
        compositePass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

        guard let compositeEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: compositePass) else {
            return false
        }
        compositeEncoder.setRenderPipelineState(compositePipeline)
        var composite = CrystalCompositeUniforms()
        compositeEncoder.setFragmentBytes(&composite, length: MemoryLayout<CrystalCompositeUniforms>.stride, index: 0)
        compositeEncoder.setFragmentTexture(scene, index: 0)
        compositeEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        compositeEncoder.endEncoding()

        return true
    }

    /// Offscreen render used by the `--snapshot` diagnostic mode.
    func renderOffscreen(
        target: MTLTexture,
        viewport: CGSize,
        drawableSize: CGSize,
        dpr: Float
    ) -> MTLCommandBuffer? {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }
        guard encode(
            commandBuffer: commandBuffer,
            target: target,
            viewport: viewport,
            drawableSize: drawableSize,
            dpr: dpr
        ) else {
            return nil
        }
        commandBuffer.commit()
        return commandBuffer
    }

    // MARK: Resources

    private func ensureSceneTexture(size: CGSize) -> MTLTexture? {
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        if let sceneTexture, sceneSize.width == width, sceneSize.height == height {
            return sceneTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        sceneTexture = texture
        sceneSize = MTLSize(width: width, height: height, depth: 1)
        return texture
    }

    private func updateToneBuffer() {
        palette.tones.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            toneBuffer.contents().copyMemory(from: base, byteCount: bytes.count)
        }
    }

    private func updateArcBuffer() {
        var values = [SIMD4<Float>](repeating: .zero, count: 4)
        for (index, arc) in arcs.prefix(4).enumerated() {
            let strength = sin(Float.pi * arc.life / arc.duration) * arc.strength
            values[index] = SIMD4<Float>(arc.start, arc.span, arc.curl, strength)
        }
        values.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            arcBuffer.contents().copyMemory(from: base, byteCount: bytes.count)
        }
    }

    private func rebuildParticlesIfNeeded() {
        guard particleCount != settings.particleCount else { return }
        let particles = CrystalSimulation.dust(count: settings.particleCount)
        guard let buffer = try? Self.makeParticleBuffer(device: device, particles: particles) else {
            return
        }
        particleBuffer = buffer
        particleCount = particles.count
    }

    // MARK: Factories

    private static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary,
        vertex: String,
        fragment: String,
        pixelFormat: MTLPixelFormat,
        additive: Bool
    ) throws -> MTLRenderPipelineState {
        guard let vertexFunction = library.makeFunction(name: vertex) else {
            throw CrystalRenderError.missingFunction(vertex)
        }
        guard let fragmentFunction = library.makeFunction(name: fragment) else {
            throw CrystalRenderError.missingFunction(fragment)
        }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = pixelFormat
        if additive {
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .one
        }
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    private static func makeBuffer<T>(device: MTLDevice, values: [T]) throws -> MTLBuffer {
        let length = max(1, values.count) * MemoryLayout<T>.stride
        if values.isEmpty {
            guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
                throw CrystalRenderError.bufferAllocation
            }
            return buffer
        }
        let buffer = values.withUnsafeBytes { bytes -> MTLBuffer? in
            guard let base = bytes.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: bytes.count, options: .storageModeShared)
        }
        guard let buffer else { throw CrystalRenderError.bufferAllocation }
        return buffer
    }

    private static func makeParticleBuffer(
        device: MTLDevice,
        particles: [CrystalDustParticle]
    ) throws -> MTLBuffer {
        if particles.isEmpty {
            guard let buffer = device.makeBuffer(length: 16, options: .storageModeShared) else {
                throw CrystalRenderError.bufferAllocation
            }
            return buffer
        }
        let buffer = particles.withUnsafeBytes { bytes -> MTLBuffer? in
            guard let base = bytes.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: bytes.count, options: .storageModeShared)
        }
        guard let buffer else { throw CrystalRenderError.bufferAllocation }
        return buffer
    }
}

// MARK: - Shader source lookup

enum CrystalShaderSource {
    static func load() throws -> String {
        var candidates: [URL] = []

        if let bundled = Bundle.main.url(forResource: "Crystal", withExtension: "metal", subdirectory: "Shaders") {
            candidates.append(bundled)
        }
        if let flat = Bundle.main.url(forResource: "Crystal", withExtension: "metal") {
            candidates.append(flat)
        }

        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Shaders/Crystal.metal")
        candidates.append(repo)

        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/Shaders/Crystal.metal")
        )

        for url in candidates {
            if let source = try? String(contentsOf: url, encoding: .utf8), !source.isEmpty {
                return source
            }
        }

        Log.write("metal: Crystal.metal not found in bundle or repository")
        throw CrystalRenderError.shaderSourceNotFound
    }
}
