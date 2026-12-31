import AppKit
import SwiftUI

final class ScratchpadModel: ObservableObject {
    @Published var text: String = "" {
        didSet {
            guard isInitialized else { return }
            scheduleSave()
        }
    }

    @Published var focusToken: UUID = UUID()

    private let fileURL: URL
    private let writeQueue = DispatchQueue(label: "dev.ruspher.scratchpad", qos: .utility)
    private var saveWork: DispatchWorkItem?
    private var isInitialized = false

    init(directory: URL? = nil) {
        let baseDirectory: URL
        if let directory {
            baseDirectory = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            baseDirectory = appSupport.appendingPathComponent("Ruspher", isDirectory: true)
        }
        self.fileURL = baseDirectory.appendingPathComponent("scratchpad.txt")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                self.text = try String(contentsOf: fileURL, encoding: .utf8)
            } catch {
                Log.write("Scratchpad: failed to read scratchpad.txt: \(error.localizedDescription)")
            }
        }
        self.isInitialized = true
    }

    var wordCount: Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    func clear() {
        text = ""
    }

    func flush() {
        saveWork?.cancel()
        saveWork = nil
        persist(text)
        writeQueue.sync {}
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = text
        let work = DispatchWorkItem { [weak self] in
            self?.persist(snapshot)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func persist(_ snapshot: String) {
        let target = fileURL
        writeQueue.async {
            do {
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try snapshot.write(to: target, atomically: true, encoding: .utf8)
            } catch {
                Log.write("Scratchpad: failed to write scratchpad.txt: \(error.localizedDescription)")
            }
        }
    }
}

/// Lightweight floating draft window (`⌃⌥N`) for dictating thoughts without
/// hunting for an open text field first.
final class ScratchpadController: NSObject, NSWindowDelegate {
    let model = ScratchpadModel()
    private var panel: NSPanel?
    private var previousApp: NSRunningApplication?

    var onCopy: ((String) -> Void)?
    var onInsert: ((String) -> Void)?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = L10n.tr("scratchpad.title")
            panel.titlebarAppearsTransparent = true
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.minSize = NSSize(width: 340, height: 220)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.delegate = self

            let view = ScratchpadView(
                model: model,
                onCopy: { [weak self] in
                    guard let self, !self.model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    self.onCopy?(self.model.text)
                },
                onInsert: { [weak self] in
                    guard let self else { return }
                    let text = self.model.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    let target = self.previousApp
                    self.hide(restoreFocus: false)
                    if let target, !target.isTerminated {
                        target.activate(options: [])
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                        self?.onInsert?(text)
                    }
                },
                onClear: { [weak self] in
                    self?.model.clear()
                }
            )
            panel.contentView = NSHostingView(rootView: view)
            panel.center()
            self.panel = panel
        }

        panel?.title = L10n.tr("scratchpad.title")
        model.focusToken = UUID()
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func hide(restoreFocus: Bool = true) {
        model.flush()
        panel?.orderOut(nil)
        if restoreFocus, let app = previousApp, !app.isTerminated {
            app.activate(options: [])
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.flush()
        if let app = previousApp, !app.isTerminated {
            app.activate(options: [])
        }
    }
}

private struct ScratchpadView: View {
    @ObservedObject var model: ScratchpadModel
    var onCopy: () -> Void
    var onInsert: () -> Void
    var onClear: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isEditorFocused: Bool

    private var palette: RSPalette { RSPalette(colorScheme: colorScheme) }
    private var hasText: Bool {
        !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            RSAmbientBackground()

            VStack(spacing: 0) {
                TextEditor(text: $model.text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.ink)
                    .scrollContentBackground(.hidden)
                    .focused($isEditorFocused)
                    .padding(.horizontal, 16)
                    .padding(.top, 34)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Text(L10n.tr("scratchpad.stats", model.wordCount, model.text.count))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.muted)
                        .monospacedDigit()

                    Spacer()

                    RSSecondaryButton(
                        title: L10n.tr("scratchpad.clear"),
                        isEnabled: !model.text.isEmpty,
                        compact: true,
                        action: onClear
                    )

                    RSSecondaryButton(
                        title: L10n.tr("scratchpad.copy"),
                        isEnabled: hasText,
                        compact: true,
                        action: onCopy
                    )

                    RSPrimaryButton(
                        title: L10n.tr("scratchpad.insert"),
                        isEnabled: hasText,
                        compact: true,
                        action: onInsert
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.sidebarBg.opacity(palette.isDark ? 0.72 : 0.88))
            }
        }
        .tint(palette.primaryBg)
        .onAppear {
            DispatchQueue.main.async {
                isEditorFocused = true
            }
        }
        .onChange(of: model.focusToken) { _, _ in
            DispatchQueue.main.async {
                isEditorFocused = true
            }
        }
    }
}
