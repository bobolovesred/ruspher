import SwiftUI

// MARK: - Geometry

enum RSMetrics {
    static let windowRadius: CGFloat = 20
    static let cardRadius: CGFloat = 20
    static let outerPadding: CGFloat = 16
    static let cardGap: CGFloat = 14
}

// MARK: - Color helpers

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

// MARK: - Contrast & theme tokens

/// WCAG 2.1 contrast helpers and the raw hex values for the palette surfaces
/// where muted text is rendered. Kept as hex constants so tests can verify
/// the contrast ratios without rendering SwiftUI views.
enum RSContrast {
    static func relativeLuminance(hex: UInt32) -> Double {
        let channels = [
            Double((hex >> 16) & 0xFF) / 255.0,
            Double((hex >> 8) & 0xFF) / 255.0,
            Double(hex & 0xFF) / 255.0
        ]
        let linear = channels.map { value -> Double in
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    static func ratio(_ first: UInt32, _ second: UInt32) -> Double {
        let a = relativeLuminance(hex: first)
        let b = relativeLuminance(hex: second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static let wcagAA = 4.5
}

enum RSThemeTokens {
    // Dark theme
    static let darkCanvas: UInt32 = 0x0B0C0E
    static let darkSurface: UInt32 = 0x141518
    static let darkSurfaceElevated: UInt32 = 0x181A1E
    static let darkSurfaceMuted: UInt32 = 0x1E2025
    static let darkSidebarActiveBg: UInt32 = 0x1E2025
    static let darkMuted: UInt32 = 0x878B95

    // Light theme
    static let lightCanvas: UInt32 = 0xF4F5F7
    static let lightSurface: UInt32 = 0xFFFFFF
    static let lightSurfaceElevated: UInt32 = 0xFFFFFF
    static let lightSurfaceMuted: UInt32 = 0xEFEFF3
    static let lightSidebarActiveBg: UInt32 = 0xEFEFF2
    static let lightMuted: UInt32 = 0x686C77

    static let darkMutedBackgrounds: [UInt32] = [
        darkCanvas, darkSurface, darkSurfaceElevated, darkSurfaceMuted, darkSidebarActiveBg
    ]
    static let lightMutedBackgrounds: [UInt32] = [
        lightCanvas, lightSurface, lightSurfaceElevated, lightSurfaceMuted, lightSidebarActiveBg
    ]
}

// MARK: - Palette

struct RSPalette {
    let isDark: Bool

    let canvas: Color
    let surface: Color
    let surfaceElevated: Color
    let surfaceMuted: Color
    let border: Color
    let borderStrong: Color
    let borderTop: Color
    let borderBottom: Color
    let borderSubtle: Color
    let ink: Color
    let muted: Color

    let primaryBg: Color
    let primaryInk: Color
    let primaryGradientStart: Color
    let primaryGradientEnd: Color

    let secondaryBg: Color
    let secondaryBorder: Color
    let secondaryInk: Color

    let lavenderBg: Color
    let lavenderInk: Color
    let limeBg: Color
    let limeInk: Color

    let sidebarBg: Color
    let sidebarActiveBg: Color

    let danger: Color
    let dangerBg: Color
    let warningBg: Color
    let warningInk: Color

    init(colorScheme: ColorScheme) {
        if colorScheme == .dark {
            isDark = true

            canvas = Color(hex: RSThemeTokens.darkCanvas)
            surface = Color(hex: RSThemeTokens.darkSurface)
            surfaceElevated = Color(hex: RSThemeTokens.darkSurfaceElevated)
            surfaceMuted = Color(hex: RSThemeTokens.darkSurfaceMuted)
            border = Color.white.opacity(0.075)
            borderStrong = Color.white.opacity(0.13)
            borderTop = Color.white.opacity(0.095)
            borderBottom = Color.white.opacity(0.03)
            borderSubtle = Color.white.opacity(0.055)
            ink = Color(hex: 0xF3F4F6)
            muted = Color(hex: RSThemeTokens.darkMuted)

            primaryBg = Color(hex: 0xB5B0FF)
            primaryInk = Color(hex: 0x111114)
            primaryGradientStart = Color(hex: 0xE2DFFF)
            primaryGradientEnd = Color(hex: 0xB3ADFF)

            secondaryBg = Color(hex: 0x1E2025)
            secondaryBorder = Color.white.opacity(0.08)
            secondaryInk = Color(hex: 0xECEEF2)

            lavenderBg = Color(hex: 0x25233D)
            lavenderInk = Color(hex: 0xE2DFFF)
            limeBg = Color(hex: 0x1F2B1A)
            limeInk = Color(hex: 0xD0EA9B)

            sidebarBg = Color(hex: 0x0A0B0D)
            sidebarActiveBg = Color(hex: RSThemeTokens.darkSidebarActiveBg)

            danger = Color(hex: 0xFF6B57)
            dangerBg = Color(hex: 0x2D1916)
            warningBg = Color(hex: 0x2B2312)
            warningInk = Color(hex: 0xF3C969)
        } else {
            isDark = false

            canvas = Color(hex: RSThemeTokens.lightCanvas)
            surface = Color(hex: RSThemeTokens.lightSurface)
            surfaceElevated = Color(hex: RSThemeTokens.lightSurfaceElevated)
            surfaceMuted = Color(hex: RSThemeTokens.lightSurfaceMuted)
            border = Color.black.opacity(0.07)
            borderStrong = Color.black.opacity(0.14)
            borderTop = Color.black.opacity(0.055)
            borderBottom = Color.black.opacity(0.08)
            borderSubtle = Color.black.opacity(0.055)
            ink = Color(hex: 0x111114)
            muted = Color(hex: RSThemeTokens.lightMuted)

            primaryBg = Color(hex: 0x111114)
            primaryInk = Color(hex: 0xFFFFFF)
            primaryGradientStart = Color(hex: 0x111114)
            primaryGradientEnd = Color(hex: 0x111114)

            secondaryBg = Color(hex: 0xFFFFFF)
            secondaryBorder = Color.black.opacity(0.09)
            secondaryInk = Color(hex: 0x111114)

            lavenderBg = Color(hex: 0xECEBFF)
            lavenderInk = Color(hex: 0x2B285C)
            limeBg = Color(hex: 0xE4F5BE)
            limeInk = Color(hex: 0x2B3B10)

            sidebarBg = Color(hex: 0xFFFFFF)
            sidebarActiveBg = Color(hex: RSThemeTokens.lightSidebarActiveBg)

            danger = Color(hex: 0xC84B31)
            dangerBg = Color(hex: 0xFDEEEB)
            warningBg = Color(hex: 0xFEF6DF)
            warningInk = Color(hex: 0x7A5700)
        }
    }

    var primaryFill: AnyShapeStyle {
        if isDark {
            AnyShapeStyle(
                LinearGradient(
                    colors: [primaryGradientStart, primaryGradientEnd],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        } else {
            AnyShapeStyle(primaryBg)
        }
    }

    var secondaryHover: Color {
        isDark ? Color(hex: 0x2A2C33) : surfaceMuted
    }

    var progressFill: Color {
        isDark ? Color(hex: 0xC9C4FF) : Color(hex: 0x9B95E8)
    }
}

// MARK: - Ambient background

struct RSAmbientBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = RSPalette(colorScheme: colorScheme)
        GeometryReader { proxy in
            let diagonal = max(proxy.size.width, proxy.size.height)
            ZStack {
                palette.canvas
                RadialGradient(
                    colors: [
                        Color(hex: 0xB5B0FF).opacity(palette.isDark ? 0.045 : 0.07),
                        Color.clear
                    ],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: diagonal * 0.9
                )
                RadialGradient(
                    colors: [
                        Color(hex: 0xC8E890).opacity(palette.isDark ? 0.025 : 0.06),
                        Color.clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 0,
                    endRadius: diagonal * 0.85
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Shared button styles

private struct RSPressableButtonStyle: ButtonStyle {
    let isHovered: Bool
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.86 : 1.0) : 0.42)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
    }
}

private struct RSIconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Card

struct RSCard<Content: View>: View {
    let padding: CGFloat
    let content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(padding: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        let palette = RSPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(cornerRadius: RSMetrics.cardRadius, style: .continuous)
        let sheen = LinearGradient(
            colors: palette.isDark
                ? [Color.white.opacity(0.024), Color.clear]
                : [Color(hex: 0xFFFFFF), Color(hex: 0xFFFFFF)],
            startPoint: .top,
            endPoint: .bottom
        )
        let borderGradient = LinearGradient(
            colors: [palette.borderTop, palette.borderBottom],
            startPoint: .top,
            endPoint: .bottom
        )

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background {
                shape
                    .fill(palette.surface)
                    .overlay {
                        shape.fill(sheen)
                    }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(borderGradient, lineWidth: 1)
            }
            .shadow(
                color: palette.isDark
                    ? Color.black.opacity(0.28)
                    : Color.black.opacity(0.04),
                radius: palette.isDark ? 12 : 10,
                x: 0,
                y: palette.isDark ? 4 : 3
            )
    }
}

// MARK: - Spinner

struct RSSpinner: View {
    let color: Color
    var size: CGFloat = 12
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.12, to: 0.78)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.14), lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
    }
}

// MARK: - Primary button

struct RSPrimaryButton: View {
    let title: String
    var systemImage: String?
    var shortcut: String?
    var showsProgress: Bool = false
    var isEnabled: Bool = true
    var compact: Bool = false
    var minWidth: CGFloat?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(
        title: String,
        systemImage: String? = nil,
        shortcut: String? = nil,
        showsProgress: Bool = false,
        isEnabled: Bool = true,
        compact: Bool = false,
        minWidth: CGFloat? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.showsProgress = showsProgress
        self.isEnabled = isEnabled
        self.compact = compact
        self.minWidth = minWidth
        self.action = action
    }

    var body: some View {
        let palette = RSPalette(colorScheme: colorScheme)
        let shortcutOpacity: Double = palette.isDark ? 0.55 : 0.7
        Button(action: action) {
            HStack(spacing: compact ? 5 : 6) {
                if showsProgress {
                    RSSpinner(color: palette.primaryInk, size: compact ? 10 : 11)
                }
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                        .foregroundStyle(palette.primaryInk.opacity(shortcutOpacity))
                }
            }
            .foregroundStyle(palette.primaryInk)
            .padding(.horizontal, compact ? 12 : 17)
            .frame(minWidth: minWidth)
            .frame(height: compact ? 28 : 34)
            .background {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(palette.primaryFill)
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.09 : 0))
                }
            }
            .overlay {
                if palette.isDark {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.45), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
            }
            .shadow(
                color: palette.isDark
                    ? Color(hex: 0xB5B0FF).opacity(0.18)
                    : Color.black.opacity(0.14),
                radius: palette.isDark ? 8 : 6,
                x: 0,
                y: 2
            )
        }
        .buttonStyle(RSPressableButtonStyle(isHovered: isHovered, isEnabled: isEnabled))
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: isHovered)
    }
}

// MARK: - Secondary button

struct RSSecondaryButton: View {
    let title: String
    var systemImage: String?
    var isEnabled: Bool = true
    var isDestructive: Bool = false
    var compact: Bool = false
    var minWidth: CGFloat?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(
        title: String,
        systemImage: String? = nil,
        isEnabled: Bool = true,
        isDestructive: Bool = false,
        compact: Bool = false,
        minWidth: CGFloat? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
        self.compact = compact
        self.minWidth = minWidth
        self.action = action
    }

    var body: some View {
        let palette = RSPalette(colorScheme: colorScheme)
        let foreground = isDestructive ? palette.danger : palette.secondaryInk
        let fill: Color = {
            if isDestructive && isHovered { return palette.dangerBg }
            return isHovered ? palette.secondaryHover : palette.secondaryBg
        }()
        let borderColor = isDestructive && isHovered
            ? palette.danger.opacity(0.35)
            : palette.secondaryBorder

        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 10 : 15)
            .frame(minWidth: minWidth)
            .frame(height: compact ? 28 : 34)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(RSPressableButtonStyle(isHovered: isHovered, isEnabled: isEnabled))
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: isHovered)
    }
}
