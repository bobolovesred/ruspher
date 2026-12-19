import Foundation
import simd

// MARK: - Mode & settings

enum CrystalMode: String {
    case recording
    case transcribing
}

/// Values mirror the props that index.html passed to CrystalizedBall.
struct CrystalSettings {
    var color: SIMD3<Float>
    var strands: Int
    var crackle: Float
    var flares: Float
    var glow: Float
    var sparks: Float
    var particleCount: Int
    var fill: Float
    var motion: Int
    var shape: Int
    var depth: Float
    var sway: Float
    var twinkle: Float
    var haze: Float
    var speed: Float
    var dustSpeed: Float
    var size: Float

    static let recording = CrystalSettings(
        color: CrystalColor.hex(0x9675FF),
        strands: 5,
        crackle: 0.34,
        flares: 0.28,
        glow: 0.56,
        sparks: 0.22,
        particleCount: 3200,
        fill: 0.52,
        motion: 0,
        shape: 1,
        depth: 0.65,
        sway: 0.65,
        twinkle: 0.55,
        haze: 0.62,
        speed: 0.95,
        dustSpeed: 0.9,
        size: 0.44
    )

    static let transcribing = CrystalSettings(
        color: CrystalColor.hex(0x52B8FF),
        strands: 3,
        crackle: 0.20,
        flares: 0.25,
        glow: 0.54,
        sparks: 0.14,
        particleCount: 3200,
        fill: 0.5,
        motion: 3,
        shape: 1,
        depth: 0.65,
        sway: 0.45,
        twinkle: 0.45,
        haze: 0.78,
        speed: 0.55,
        dustSpeed: 0.75,
        size: 0.49
    )

    static func forMode(_ mode: CrystalMode) -> CrystalSettings {
        mode == .recording ? .recording : .transcribing
    }
}

// MARK: - Palette

struct CrystalPalette {
    var rim: SIMD3<Float>
    var rimHot: SIMD3<Float>
    var rimMid: SIMD3<Float>
    var rimDeep: SIMD3<Float>
    var spark: SIMD3<Float>
    var sparkGlow: SIMD3<Float>
    var haze: SIMD3<Float>
    var edge: SIMD3<Float>
    var tones: [SIMD4<Float>]

    static func make(for color: SIMD3<Float>) -> CrystalPalette {
        let c = SIMD3<Double>(Double(color.x), Double(color.y), Double(color.z))
        let white = SIMD3<Double>(repeating: 1)
        let black = SIMD3<Double>(repeating: 0)

        func f(_ value: SIMD3<Double>) -> SIMD3<Float> {
            SIMD3<Float>(Float(value.x), Float(value.y), Float(value.z))
        }

        let toneValues: [SIMD3<Double>] = [
            CrystalColor.shift(c, hue: 0, lightness: -0.06, chroma: 1),
            CrystalColor.shift(c, hue: 16, lightness: -0.02, chroma: 1),
            CrystalColor.shift(c, hue: -16, lightness: -0.12, chroma: 1.05),
            CrystalColor.shift(CrystalColor.blend(c, white, 0.25), hue: 0, lightness: 0.04, chroma: 1),
            CrystalColor.blend(c, white, 0.7)
        ]

        return CrystalPalette(
            rim: f(c),
            rimHot: f(CrystalColor.mix(c, white, 0.72)),
            rimMid: f(CrystalColor.mix(c, black, 0.15)),
            rimDeep: f(CrystalColor.mix(c, black, 0.45)),
            spark: f(CrystalColor.mix(c, white, 0.45)),
            sparkGlow: f(CrystalColor.shift(c, hue: 0, lightness: -0.15, chroma: 1)),
            haze: f(CrystalColor.mix(c, black, 0.6)),
            edge: f(CrystalColor.shift(c, hue: 0, lightness: -0.3, chroma: 0.9)),
            tones: toneValues.map { value in
                let tone = f(value)
                return SIMD4<Float>(tone.x, tone.y, tone.z, 0)
            }
        )
    }
}

// MARK: - Deterministic data

struct CrystalStrands {
    var harmonics: [SIMD4<Float>]
    var rates: [SIMD4<Float>]
    var phases: [SIMD4<Float>]
    var flareHarmonics: [SIMD4<Float>]
    var flareRates: [SIMD4<Float>]
    var flarePhases: [SIMD4<Float>]
}

struct CrystalDustParticle {
    var home: SIMD4<Float>
    var seed: SIMD4<Float>
}

struct CrystalRNG {
    private var state: UInt32

    init(seed: UInt32) {
        state = seed
    }

    /// Bit-exact port of the seeded() helper used by the WebGL component.
    mutating func next() -> Double {
        state = state &+ 0x6d2b79f5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4294967296.0
    }
}

enum CrystalSimulation {
    static func strands() -> CrystalStrands {
        var rng = CrystalRNG(seed: 99)
        let bands: [(low: Double, high: Double, slow: Double, fast: Double)] = [
            (6, 12, 0.6, 1.6),
            (18, 34, 1.5, 3.5),
            (40, 70, 3, 7),
            (80, 130, 6, 12)
        ]

        var harmonics: [Float] = []
        var rates: [Float] = []
        var phases: [Float] = []
        var flareHarmonics: [Float] = []
        var flareRates: [Float] = []
        var flarePhases: [Float] = []

        for strand in 0..<8 {
            for band in bands {
                harmonics.append(Float((band.low + rng.next() * (band.high - band.low)).rounded()))
                let baseRate = band.slow + rng.next() * (band.fast - band.slow)
                let sign: Double = rng.next() < 0.5 ? -1 : 1
                rates.append(Float(baseRate * sign))
                phases.append(Float(rng.next() * Double.pi * 2))
            }

            for _ in 0..<3 {
                flareHarmonics.append(Float(4 + floor(rng.next() * 6)))
                let baseRate = 0.4 + rng.next() * 0.8
                let sign: Double = rng.next() < 0.5 ? -1 : 1
                flareRates.append(Float(baseRate * sign))
                flarePhases.append(Float(rng.next() * Double.pi * 2))
            }

            if strand == 0 {
                flareHarmonics.append(0.75)
                flareRates.append(1.15)
                flarePhases.append(1)
            } else {
                flareHarmonics.append(Float(0.95 + rng.next() * 0.3))
                flareRates.append(Float(0.8 + rng.next() * 0.2))
                flarePhases.append(Float(0.7 + rng.next() * 0.25))
            }
        }

        func pack(_ values: [Float]) -> [SIMD4<Float>] {
            stride(from: 0, to: values.count, by: 4).map { index in
                SIMD4<Float>(values[index], values[index + 1], values[index + 2], values[index + 3])
            }
        }

        return CrystalStrands(
            harmonics: pack(harmonics),
            rates: pack(rates),
            phases: pack(phases),
            flareHarmonics: pack(flareHarmonics),
            flareRates: pack(flareRates),
            flarePhases: pack(flarePhases)
        )
    }

    /// Port of buildDust(): the same seeded distribution and the same
    /// home/seed values that were uploaded to the WebGL textures.
    static func dust(count requested: Int) -> [CrystalDustParticle] {
        let count = min(40_000, max(0, requested))
        guard count > 0 else { return [] }

        var rng = CrystalRNG(seed: 1337)
        var particles: [CrystalDustParticle] = []
        particles.reserveCapacity(count)

        var index = 0
        var guardCount = 0

        while index < count && guardCount < count * 80 {
            guardCount += 1

            let x: Double
            let y: Double
            let tone: Int

            if rng.next() < 0.28 {
                let angle = rng.next() * Double.pi * 2
                let radius = 0.87 + sqrt(rng.next()) * 0.105
                x = cos(angle) * radius
                y = sin(angle) * radius

                if rng.next() > smooth(-0.6, 0.3, -y) {
                    continue
                }

                let q = rng.next()
                tone = q < 0.5 ? 3 : q < 0.8 ? 2 : 1
            } else {
                x = rng.next() * 2 - 1
                y = rng.next() * 2 - 1
                let radius = hypot(x, y)
                if radius > 0.975 {
                    continue
                }

                let bowl = pow(smooth(-0.25, 0.85, -y), 1.3)
                let band = smooth(0.66, 0.96, radius) * smooth(-0.7, 0.3, -y)
                let weight = max(bowl, band * 0.9)

                if rng.next() > 0.012 + 0.988 * weight {
                    continue
                }

                if weight < 0.12 {
                    tone = 4
                } else {
                    let q = rng.next()
                    tone = q < 0.32 ? 0 : q < 0.52 ? 1 : q < 0.8 ? 2 : 3
                }
            }

            let chord = sqrt(max(0, 0.95 - x * x - y * y))
            let home = SIMD4<Float>(
                Float(x),
                Float(y),
                Float((rng.next() * 2 - 1) * chord),
                Float(tone)
            )

            let seedX: Double
            if tone == 4 {
                seedX = 1.8
            } else if rng.next() < 0.22 {
                seedX = 2.1
            } else {
                seedX = 1.3
            }

            let seedY = rng.next()
            let seedZ = 2.5 + rng.next() * 3.5
            let seedW = 0.16 + rng.next() * 0.26
            let seed = SIMD4<Float>(
                Float(seedX),
                Float(seedY),
                Float(seedZ),
                Float(seedW)
            )

            particles.append(CrystalDustParticle(home: home, seed: seed))
            index += 1
        }

        return particles
    }

    // MARK: - Helpers

    static func smooth(_ edge0: Double, _ edge1: Double, _ value: Double) -> Double {
        let t = clamp((value - edge0) / (edge1 - edge0), 0, 1)
        return t * t * (3 - 2 * t)
    }

    static func smooth(_ edge0: Float, _ edge1: Float, _ value: Float) -> Float {
        let t = clamp((value - edge0) / (edge1 - edge0), 0, 1)
        return t * t * (3 - 2 * t)
    }

    static func easeOut(_ t: Float) -> Float {
        1 - pow(1 - t, 3)
    }

    static func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        min(max(value, low), high)
    }

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }
}

// MARK: - Color math (OKLab, same constants as the WebGL source)

enum CrystalColor {
    static func hex(_ value: UInt32) -> SIMD3<Float> {
        SIMD3<Float>(
            Float((value >> 16) & 0xff) / 255,
            Float((value >> 8) & 0xff) / 255,
            Float(value & 0xff) / 255
        )
    }

    static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func toGamma(_ c: Double) -> Double {
        c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func toOklab(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let r = toLinear(rgb.x)
        let g = toLinear(rgb.y)
        let b = toLinear(rgb.z)

        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)

        return SIMD3<Double>(
            0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
        )
    }

    static func fromOklab(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let l = pow(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z, 3)
        let m = pow(lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z, 3)
        let s = pow(lab.x - 0.0894841775 * lab.y - 1.291485548 * lab.z, 3)

        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s

        func encode(_ value: Double) -> Double {
            CrystalSimulation.clamp(toGamma(CrystalSimulation.clamp(value, 0, 1)), 0, 1)
        }

        return SIMD3<Double>(encode(r), encode(g), encode(b))
    }

    static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        a + (b - a) * t
    }

    static func blend(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        fromOklab(mix(toOklab(a), toOklab(b), t))
    }

    static func shift(_ rgb: SIMD3<Double>, hue: Double, lightness: Double, chroma: Double) -> SIMD3<Double> {
        let lab = toOklab(rgb)
        let c = hypot(lab.y, lab.z) * chroma
        let h = atan2(lab.z, lab.y) + hue * Double.pi / 180
        return fromOklab(SIMD3<Double>(
            CrystalSimulation.clamp(lab.x + lightness, 0, 1),
            c * cos(h),
            c * sin(h)
        ))
    }
}
