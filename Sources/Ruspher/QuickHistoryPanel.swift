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
    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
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
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        } else if previousApp?.isTerminated == true {
            previousApp = nil
        }

        model.allEntries = history.entries
        model.query = ""
        model.selectedIndex = 0
        model.hoveredID = nil
        model.copiedID = nil
        model.focusToken = UUID()

        if panel == nil {
            let panel = QuickHistoryPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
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

        let initialCount = model.filteredEntries.count
        let targetHeight = CGFloat(min(480, max(180, 122 + initialCount * 52)))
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
            let items = self.model.filteredEntries
            switch event.keyCode {
            case 53: // Esc
                self.hide(restoreFocus: true)
                return nil
            case 126: // Up arrow
                if !items.isEmpty {
                    self.model.selectedIndex = max(0, self.model.selectedIndex - 1)
                }
                return nil
            case 125: // Down arrow
                if !items.isEmpty {
                    self.model.selectedIndex = min(items.count - 1, self.model.selectedIndex + 1)
                }
                return nil
            case 36, 76: // Return / Enter
                // Let the input method confirm an active composition instead of
                // inserting the highlighted snippet mid-composition.
                if self.isComposingText() {
                    return event
                }
                if items.indices.contains(self.model.selectedIndex) {
                    self.commitInsert(items[self.model.selectedIndex].text)
                } else {
                    self.hide(restoreFocus: true)
                }
                return nil
            case 8: // C
                if event.modifierFlags.contains(.command),
                   items.indices.contains(self.model.selectedIndex) {
                    // Let Cmd+C copy highlighted text inside the search box if selected.
                    if let editor = self.panel?.firstResponder as? NSTextView,
                       editor.selectedRange().length > 0 {
                        return event
                    }
                    self.commitCopy(items[self.model.selectedIndex].text)
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func isComposingText() -> Bool {
        guard let responder = panel?.firstResponder else { return false }
        if let client = responder as? NSTextInputClient, client.hasMarkedText() {
            return true
        }
        if let textView = responder as? NSTextView, textView.hasMarkedText() {
            return true
        }
        return false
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

final class QuickHistoryModel: ObservableObject {
    @Published var allEntries: [HistoryEntry] = []
    @Published var query: String = "" {
        didSet {
            if query != oldValue {
                selectedIndex = 0
            }
        }
    }
    @Published var selectedIndex: Int = 0
    @Published var hoveredID: UUID?
    @Published var copiedID: UUID?
    @Published var focusToken: UUID = UUID()

    var filteredEntries: [HistoryEntry] {
        Self.filter(entries: allEntries, query: query)
    }

    static func filter(entries: [HistoryEntry], query: String, emptyLimit: Int = 12, searchLimit: Int = 20) -> [HistoryEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(entries.prefix(emptyLimit))
        }
        return Array(
            entries.filter { entry in
                entry.text.localizedCaseInsensitiveContains(trimmed)
                    || entry.appName.localizedCaseInsensitiveContains(trimmed)
                    || (entry.originalText?.localizedCaseInsensitiveContains(trimmed) ?? false)
            }
            .prefix(searchLimit)
        )
    }
}

private struct QuickHistoryView: View {
    @ObservedObject var model: QuickHistoryModel
    @FocusState private var isSearchFocused: Bool
    var onSelectInsert: (HistoryEntry) -> Void
    var onSelectCopy: (HistoryEntry) -> Void
    var onClose: () -> Void

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        let items = model.filteredEntries
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.59, green: 0.46, blue: 1.0))
                Text(L10n.tr("quick.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                Spacer()
                Text(L10n.tr("quick.hints"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.42))
            }
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 8)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.42))
                TextField(L10n.tr("quick.search_placeholder"), text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.94))
                    .focused($isSearchFocused)
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.40))
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider().overlay(Color.white.opacity(0.08))

            if items.isEmpty {
                VStack(spacing: 6) {
                    Text(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? L10n.tr("quick.empty_title")
                         : L10n.tr("quick.no_results"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.70))
                    if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(L10n.tr("quick.empty_subtitle"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.42))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, entry in
                                row(
                                    entry,
                                    isSelected: index == model.selectedIndex,
                                    isHovered: model.hoveredID == entry.id
                                )
                                .id(entry.id)
                                .onHover { hovering in
                                    if hovering {
                                        model.hoveredID = entry.id
                                    } else if model.hoveredID == entry.id {
                                        model.hoveredID = nil
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: model.selectedIndex) { _, newIndex in
                        guard items.indices.contains(newIndex) else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(items[newIndex].id, anchor: .center)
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
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: model.focusToken) { _, _ in
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }

    private func row(_ entry: HistoryEntry, isSelected: Bool, isHovered: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                onSelectInsert(entry)
            } label: {
                HStack(spacing: 0) {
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
                            if let pair = entry.translationPair {
                                Text("·")
                                Text(pair)
                                    .foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.26).opacity(0.85))
                            }
                        }
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(isSelected ? 0.56 : 0.36))
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                onSelectCopy(entry)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(isSelected || isHovered ? 0.72 : 0.36))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help(L10n.tr("common.copy"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(rowBackground(isSelected: isSelected, isHovered: isHovered))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Color(red: 0.59, green: 0.46, blue: 1.0).opacity(0.35) : Color.clear, lineWidth: 0.6)
        )
    }

    private func rowBackground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return Color(red: 0.59, green: 0.46, blue: 1.0).opacity(0.22)
        }
        if isHovered {
            return Color.white.opacity(0.05)
        }
        return Color.clear
    }
}
