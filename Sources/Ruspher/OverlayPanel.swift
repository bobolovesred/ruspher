import SwiftUI
import AppKit

enum OverlayState: Equatable {
    case hidden
    case recording
    case transcribing
    case message
}

enum OverlayBadgeStyle: Equatable {
    case translation
    case command
}

final class OverlayModel: ObservableObject {
    @Published var state: OverlayState = .hidden
    @Published var currentLevel: Float = 0
    @Published var message: String = ""
    @Published var messageID: UInt64 = 0
    @Published var accentHex: UInt32 = 0x9675FF
    @Published var micSilentWarning: Bool = false
    @Published var handsFree: Bool = false
    @Published var recordingStartedAt: Date?
    @Published var translationBadge: String?
    @Published var badgeStyle: OverlayBadgeStyle = .translation

    private var previousRawLevel: Float = 0

    func pushLevel(_ level: Float) {
        let clamped = min(1, max(0, level))
        let smoothed = max(clamped, previousRawLevel * 0.72)
        previousRawLevel = clamped
        if smoothed == 0 && currentLevel != 0 || abs(smoothed - currentLevel) > 0.008 {
            currentLevel = smoothed
        }
    }

    func resetLevels() {
        previousRawLevel = 0
        if currentLevel != 0 {
            currentLevel = 0
        }
    }
}

final class OverlayController {
    static let pillSize = NSSize(width: 70, height: 70)
    static let panelSize = NSSize(width: 240, height: 116)
    static let padX: CGFloat = (panelSize.width - pillSize.width) / 2
    static let padY: CGFloat = (panelSize.height - pillSize.height) / 2

    let model = OverlayModel()
    private var panel: NSPanel?
    private var lastAnchor: CGRect?
    private var stateToken = UUID()
    private var messageHideWork: DispatchWorkItem?
    private var nextMessageID: UInt64 = 0

    var onStateChange: ((OverlayState) -> Void)?

    func setup() {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let host = NSHostingView(rootView: PillView(model: model))
        host.frame = NSRect(origin: .zero, size: Self.panelSize)
        host.wantsLayer = true
        panel.contentView = host

        self.panel = panel
    }

    func show(_ state: OverlayState, message: String = "", anchor: CGRect? = nil) {
        cancelMessageHide()
        nextMessageID &+= 1
        model.messageID = nextMessageID
        model.message = message
        if state == .recording {
            model.resetLevels()
            lastAnchor = anchor
        } else if let anchor {
            lastAnchor = anchor
        }

        let token = UUID()
        stateToken = token

        position(anchor: anchor ?? lastAnchor)

        guard let panel else { return }

        if panel.isVisible {
            withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
                model.state = state
            }
        } else {
            // Show the (empty) panel first, then insert the button on the next
            // runloop so SwiftUI actually plays the insertion transition.
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stateToken == token else { return }
                withAnimation(.spring(response: 0.46, dampingFraction: 0.76)) {
                    self.model.state = state
                }
            }
        }
        onStateChange?(state)
    }

    func message(_ text: String, autoHide: TimeInterval = 1.6) {
        show(.message, message: text)
        let token = model.messageID
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.model.state == .message,
                  self.model.messageID == token else { return }
            self.hide()
        }
        messageHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHide, execute: work)
    }

    private func cancelMessageHide() {
        messageHideWork?.cancel()
        messageHideWork = nil
    }

    func hide() {
        cancelMessageHide()
        onStateChange?(.hidden)
        let token = UUID()
        stateToken = token

        guard let panel, panel.isVisible else {
            model.state = .hidden
            return
        }

        withAnimation(.easeOut(duration: 0.24)) {
            model.state = .hidden
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self, weak panel] in
            guard let self, let panel, self.stateToken == token, self.model.state == .hidden else { return }
            panel.orderOut(nil)
        }
    }

    // MARK: - Positioning

    private func position(anchor: CGRect?) {
        guard let panel, let fallbackScreen = NSScreen.main ?? NSScreen.screens.first else { return }
        let pill = Self.pillSize
        let padX = Self.padX
        let padY = Self.padY

        if let anchor,
           anchor.width.isFinite, anchor.height.isFinite,
           anchor.width > 1 || anchor.height > 1 {
            let center = CGPoint(x: anchor.midX, y: anchor.midY)
            let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? fallbackScreen

            var pillOrigin = CGPoint(x: anchor.midX - pill.width / 2, y: anchor.minY - pill.height - 10)
            if pillOrigin.y < screen.visibleFrame.minY + 8 {
                pillOrigin.y = anchor.maxY + 10
            }
            if pillOrigin.y + pill.height > screen.visibleFrame.maxY {
                pillOrigin.y = screen.visibleFrame.maxY - pill.height - 8
            }
            let minX = screen.visibleFrame.minX + 8
            let maxX = screen.visibleFrame.maxX - pill.width - 8
            pillOrigin.x = min(max(pillOrigin.x, minX), maxX)

            panel.setFrame(
                NSRect(
                    x: pillOrigin.x - padX,
                    y: pillOrigin.y - padY,
                    width: Self.panelSize.width,
                    height: Self.panelSize.height
                ),
                display: true
            )
            return
        }

        let frame = fallbackScreen.visibleFrame
        let pillOrigin = CGPoint(x: frame.midX - pill.width / 2, y: frame.minY + 72)
        panel.setFrame(
            NSRect(
                x: pillOrigin.x - padX,
                y: pillOrigin.y - padY,
                width: Self.panelSize.width,
                height: Self.panelSize.height
            ),
            display: true
        )
    }
}

// MARK: - Views

struct PillView: View {
    @ObservedObject var model: OverlayModel

    private var isActive: Bool {
        model.state == .recording || model.state == .transcribing
    }

    private var isTranscribing: Bool {
        model.state == .transcribing
    }

    private var accentColor: Color {
        if isTranscribing {
            return Color(red: 0.32, green: 0.72, blue: 1.0)
        }
        let r = Double((model.accentHex >> 16) & 0xFF) / 255.0
        let g = Double((model.accentHex >> 8) & 0xFF) / 255.0
        let b = Double(model.accentHex & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    var body: some View {
        ZStack {
            orbLens
                .opacity(isActive ? 1 : 0)
                .scaleEffect(isActive ? 1 : 0.72)
                .animation(.spring(response: 0.42, dampingFraction: 0.76), value: model.state)

            if model.state == .recording && model.micSilentWarning {
                silencePill
                    .offset(y: OverlayController.pillSize.height / 2 + 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else if let badge = model.translationBadge, isActive {
                let label: String = {
                    guard model.state == .transcribing else { return badge }
                    return model.badgeStyle == .command
                        ? L10n.tr("overlay.command_running")
                        : L10n.tr("overlay.translating")
                }()
                translationPill(text: label, style: model.badgeStyle)
                    .offset(y: OverlayController.pillSize.height / 2 + 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else if model.state == .recording && model.handsFree, let startedAt = model.recordingStartedAt {
                handsFreeTimerPill(startedAt: startedAt)
                    .offset(y: OverlayController.pillSize.height / 2 + 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            if model.state == .message {
                messagePill
                    .transition(.scale(scale: 0.90).combined(with: .opacity))
            }
        }
        .frame(width: OverlayController.panelSize.width, height: OverlayController.panelSize.height)
        .animation(.easeOut(duration: 0.20), value: model.micSilentWarning)
        .animation(.easeOut(duration: 0.20), value: model.handsFree)
        .animation(.easeOut(duration: 0.20), value: model.translationBadge)
    }

    private var orbLens: some View {
        let size = OverlayController.pillSize.width
        let level = isTranscribing ? CGFloat(0) : CGFloat(model.currentLevel)

        return ZStack {
            // Voice-reactive outer aura: a tight, dense bloom that stays
            // inside the panel instead of clipping at its edges.
            Circle()
                .fill(accentColor.opacity(isTranscribing ? 0.14 : 0.10 + level * 0.58))
                .frame(width: size + 4 + level * 12, height: size + 4 + level * 12)
                .blur(radius: 6 + level * 3)

            // Obsidian-glass circular housing so the orb pops on both light and dark apps
            Circle()
                .fill(.ultraThinMaterial)
                .overlay(
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.08, green: 0.08, blue: 0.12).opacity(0.90),
                                    Color(red: 0.03, green: 0.03, blue: 0.05).opacity(0.95)
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: size * 0.52
                            )
                        )
                )
                .frame(width: size, height: size)

            // Native Metal crystal orb inside the lens
            CrystalBallView(
                level: model.currentLevel,
                mode: isTranscribing ? .transcribing : .recording,
                active: isActive,
                accentHex: model.accentHex
            )
            .frame(width: 104, height: 104)
            .clipShape(Circle().inset(by: 17))

            // Specular glass bezel + voice rim accent + subtle transcribing sweep
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.32 + level * 0.30),
                            .white.opacity(0.06),
                            accentColor.opacity(0.30 + level * 0.72)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0 + level * 1.15
                )
                .frame(width: size, height: size)

            if isTranscribing {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    let angle = (context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.35) / 1.35) * 360.0
                    Circle()
                        .trim(from: 0, to: 0.28)
                        .stroke(
                            AngularGradient(
                                colors: [.clear, accentColor.opacity(0.92), .white.opacity(0.88)],
                                center: .center,
                                startAngle: .degrees(0),
                                endAngle: .degrees(100)
                            ),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                        )
                        .frame(width: size - 1.5, height: size - 1.5)
                        .rotationEffect(.degrees(angle))
                }
            }
        }
        .scaleEffect(1 + level * 0.04)
        .animation(.interactiveSpring(response: 0.12, dampingFraction: 0.70), value: level)
        .shadow(color: .black.opacity(0.36), radius: 14, x: 0, y: 6)
        .shadow(color: .black.opacity(0.18), radius: 3, x: 0, y: 1)
    }

    private func translationPill(text: String, style: OverlayBadgeStyle) -> some View {
        let tint: Color = style == .command
            ? Color(red: 0.13, green: 0.83, blue: 0.93)
            : Color(red: 0.96, green: 0.77, blue: 0.26)
        let icon = style == .command ? "wand.and.stars" : "translate"
        return HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(Color(red: 0.06, green: 0.06, blue: 0.09).opacity(0.82))
                )
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.55), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 3)
    }

    private func handsFreeTimerPill(startedAt: Date) -> some View {
        TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
            let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
            let minutes = elapsed / 60
            let seconds = elapsed % 60
            HStack(spacing: 6) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 6, height: 6)
                Text(String(format: "%d:%02d", minutes, seconds))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .monospacedDigit()
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(Color(red: 0.06, green: 0.06, blue: 0.09).opacity(0.80))
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(accentColor.opacity(0.45), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 3)
        }
    }

    private var silencePill: some View {
        HStack(spacing: 5) {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.orange)
            Text(L10n.tr("overlay.mic_silent"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(Color(red: 0.06, green: 0.06, blue: 0.09).opacity(0.80))
                )
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 3)
    }

    private var messagePill: some View {
        Text(model.message)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.94))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(Color(red: 0.06, green: 0.06, blue: 0.09).opacity(0.76))
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.26), .white.opacity(0.07)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: .black.opacity(0.30), radius: 12, x: 0, y: 5)
            .shadow(color: .black.opacity(0.14), radius: 2, x: 0, y: 1)
    }
}
