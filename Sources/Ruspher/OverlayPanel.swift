import SwiftUI
import AppKit

enum OverlayState: Equatable {
    case hidden
    case recording
    case transcribing
    case message
}

final class OverlayModel: ObservableObject {
    @Published var state: OverlayState = .hidden
    @Published var levels: [Float] = Array(repeating: 0, count: 48)
    @Published var message: String = ""

    func pushLevel(_ level: Float) {
        levels.removeFirst()
        levels.append(level)
    }

    func resetLevels() {
        levels = Array(repeating: 0, count: 48)
    }

    var currentLevel: Float {
        let tail = levels.suffix(8)
        return min(1, max(0, tail.max() ?? 0))
    }
}

final class OverlayController {
    static let pillSize = NSSize(width: 72, height: 72)
    static let padding: CGFloat = 28
    static let panelSize = NSSize(
        width: pillSize.width + padding * 2,
        height: pillSize.height + padding * 2
    )

    let model = OverlayModel()
    private var panel: NSPanel?
    private var lastAnchor: CGRect?
    private var hideToken: UUID?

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
        model.message = message
        if state == .recording {
            model.resetLevels()
        }

        hideToken = nil

        if let anchor { lastAnchor = anchor }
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
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.76)) {
                    self.model.state = state
                }
            }
        }
        onStateChange?(state)
    }

    func message(_ text: String, autoHide: TimeInterval = 1.6) {
        show(.message, message: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHide) { [weak self] in
            guard let self, self.model.state == .message, self.model.message == text else { return }
            self.hide()
        }
    }

    func hide() {
        onStateChange?(.hidden)
        guard let panel, panel.isVisible else {
            model.state = .hidden
            return
        }

        let token = UUID()
        hideToken = token

        withAnimation(.easeOut(duration: 0.24)) {
            model.state = .hidden
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self, weak panel] in
            guard let self, let panel, self.hideToken == token, self.model.state == .hidden else { return }
            panel.orderOut(nil)
        }
    }

    // MARK: - Positioning

    private func position(anchor: CGRect?) {
        guard let panel, let fallbackScreen = NSScreen.main ?? NSScreen.screens.first else { return }
        let pill = Self.pillSize
        let pad = Self.padding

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
                    x: pillOrigin.x - pad,
                    y: pillOrigin.y - pad,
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
                x: pillOrigin.x - pad,
                y: pillOrigin.y - pad,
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

    var body: some View {
        ZStack {
            CrystalBallView(
                level: model.currentLevel,
                mode: model.state == .transcribing ? .transcribing : .recording,
                active: isActive
            )
            .frame(width: OverlayController.panelSize.width, height: OverlayController.panelSize.height)
            .opacity(isActive ? 1 : 0)
            .scaleEffect(isActive ? 1 : 0.72)
            .animation(.spring(response: 0.46, dampingFraction: 0.76), value: model.state)

            if model.state == .message {
                messagePill
                    .transition(.scale(scale: 0.90).combined(with: .opacity))
            }
        }
        .frame(width: OverlayController.panelSize.width, height: OverlayController.panelSize.height)
        .animation(.easeOut(duration: 0.20), value: model.state)
    }

    private var messagePill: some View {
        Text(model.message)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.primary.opacity(0.92))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(Color.black.opacity(0.16))
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.13), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.20), radius: 10, x: 0, y: 4)
    }
}
