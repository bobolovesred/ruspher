import AppKit
import SwiftUI

/// Compact floating Spotlight-style picker for recent dictations (`⌃⌥H`).
final class QuickHistoryController: NSObject, NSWindowDelegate {
    private let history: HistoryStore
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private let model = QuickHistoryModel()

    var onInsert: ((String) -> Void)?
    var onCopy: ((String) -> Void)?

    init(history: HistoryStore) {
        self.history = history
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            hide(restoreFocus: true)
        } else {
            show()
        }
    }

    func show() {
        let items = Array(history.entries.prefix(12))
        previousApp = NSWorkspace.shared.frontmostApplication
        if previousApp?.bundleIdentifier == Bundle.main.bundleIdentifier {
            previousApp = nil
        }

        model.entries = items
        model.selectedIndex = 0
        model.copiedID = nil

        if panel == nil {
            let panel = QuickHistoryPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 390),
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.delegate = self

            let view = QuickHistoryView(
                model: model,
                onSelectInsert: { [weak self] entry in
                    self?.commitInsert(entry.text)
                },
                onSelectCopy: { [weak self] entry in
                    self?.commitCopy(entry.text)
                },
                onClose: { [weak self] in
                    self?.hide(restoreFocus: true)
                }
            )
            panel.contentView = NSHostingView(rootView: view)
            self.panel = panel
        }

        guard let panel else { return }

        let targetHeight = CGFloat(min(440, max(136, 78 + items.count * 52)))
        var frame = panel.frame
        frame.size = NSSize(width: 460, height: targetHeight)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vis = screen.visibleFrame
            frame.origin.x = vis.midX - frame.width / 2
            frame.origin.y = vis.midY - frame.height / 2 + 40
        }
        panel.setFrame(frame, display: true)

        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide(restoreFocus: Bool = false) {
        removeKeyMonitor()
        panel?.orderOut(nil)
        if restoreFocus, let app = previousApp {
            app.activate(options: [])
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if isVisible {
            hide(restoreFocus: false)
        }
    }

    private func commitInsert(_ text: String) {
        let app = previousApp
        hide(restoreFocus: false)
        if let app {
            app.activate(options: [])
        }
        // Give macOS focus handoff a moment before inserting into the previous field.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.onInsert?(text)
        }
    }

    private func commitCopy(_ text: String) {
        hide(restoreFocus: true)
        onCopy?(text)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            switch event.keyCode {
            case 53: // Esc
                self.hide(restoreFocus: true)
                return nil
            case 126: // Up arrow
                if !self.model.entries.isEmpty {
                    self.model.selectedIndex = max(0, self.model.selectedIndex - 1)
                }
                return nil
            case 125: // Down arrow
                if !self.model.entries.isEmpty {
                    self.model.selectedIndex = min(self.model.entries.count - 1, self.model.selectedIndex + 1)
                }
                return nil
            case 36, 76: // Return / Enter
                if self.model.entries.indices.contains(self.model.selectedIndex) {
                    self.commitInsert(self.model.entries[self.model.selectedIndex].text)
                } else {
                    self.hide(restoreFocus: true)
                }
                return nil
            case 8: // C
                if event.modifierFlags.contains(.command),
                   self.model.entries.indices.contains(self.model.selectedIndex) {
                    self.commitCopy(self.model.entries[self.model.selectedIndex].text)
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

private final class QuickHistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class QuickHistoryModel: ObservableObject {
    @Published var entries: [HistoryEntry] = []
    @Published var selectedIndex: Int = 0
    @Published var copiedID: UUID?
}

private struct QuickHistoryView: View {
    @ObservedObject var model: QuickHistoryModel
    var onSelectInsert: (HistoryEntry) -> Void
    var onSelectCopy: (HistoryEntry) -> Void
    var onClose: () -> Void

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.59, green: 0.46, blue: 1.0))
                Text("Быстрая история")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                Spacer()
                Text("⏎ вставить · ⌘C копировать · Esc")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.42))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider().overlay(Color.white.opacity(0.08))

            if model.entries.isEmpty {
                VStack(spacing: 6) {
                    Text("История пока пуста")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.70))
                    Text("Продиктуйте что-нибудь — фразы появятся здесь.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                                row(entry, isSelected: index == model.selectedIndex)
                                    .id(entry.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        model.selectedIndex = index
                                        onSelectInsert(entry)
                                    }
                                    .onHover { hovering in
                                        if hovering {
                                            model.selectedIndex = index
                                        }
                                    }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: model.selectedIndex) { _, newIndex in
                        guard model.entries.indices.contains(newIndex) else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(model.entries[newIndex].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.06, green: 0.06, blue: 0.09).opacity(0.84))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.24), .white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .preferredColorScheme(.dark)
    }

    private func row(_ entry: HistoryEntry, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text.replacingOccurrences(of: "\n", with: " ↵ "))
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.white.opacity(isSelected ? 0.96 : 0.82))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(entry.appName)
                    Text("·")
                    Text(Self.timeFormatter.string(from: entry.date))
                        .monospacedDigit()
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(isSelected ? 0.56 : 0.36))
            }

            Spacer(minLength: 8)

            Button {
                onSelectCopy(entry)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(isSelected ? 0.72 : 0.36))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help("Скопировать")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color(red: 0.59, green: 0.46, blue: 1.0).opacity(0.22) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Color(red: 0.59, green: 0.46, blue: 1.0).opacity(0.35) : Color.clear, lineWidth: 0.6)
        )
    }
}
