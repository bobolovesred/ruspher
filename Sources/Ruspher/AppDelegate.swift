import AppKit
import AVFoundation
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = AppState()
    private let history = HistoryStore()
    private let recorder = AudioRecorder()
    private let engine = TranscriptionEngine()
    private let overlay = OverlayController()
    private let hotkey = HotkeyMonitor()
    private let globalHotkey = GlobalHotkey()

    private var statusItem: NSStatusItem?
    private var modelStatusItem: NSMenuItem?
    private var copyLastItem: NSMenuItem?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var permissionTimer: Timer?
    private var previewTimer: Timer?

    private var lastTranscript: String = ""
    private var isLoadingModel = false
    private var recordingAppName = "—"
    private var recordingStartedAt: Date?
    private var recordingLimitWork: DispatchWorkItem?
    private var hitRecordingLimit = false

    private enum Phase { case idle, recording, transcribing }
    private var phase: Phase = .idle

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.write("launch axTrusted=\(TextInserter.isAccessibilityTrusted()) modelPresent=\(ModelManager.shared.isModelPresent)")
        state.axTrusted = TextInserter.isAccessibilityTrusted()

        overlay.setup()
        overlay.onStateChange = { [weak self] state in
            self?.updateStatusIcon(state)
        }

        setupStatusItem()
        setupHotkey()
        setupRecorder()
        requestPermissions()
        startPermissionPolling()
        prepareModel()
        presentStartupWindow()
        handlePreviewIfNeeded()
    }

    private var isPreviewing: Bool {
        CommandLine.arguments.contains("--preview")
    }

    private func presentStartupWindow() {
        guard !isPreviewing else { return }

        let completed = UserDefaults.standard.bool(forKey: "didCompleteOnboarding")
        if !completed {
            if ModelManager.shared.isModelPresent && state.axTrusted {
                UserDefaults.standard.set(true, forKey: "didCompleteOnboarding")
            } else {
                showOnboarding()
            }
        } else if !ModelManager.shared.isModelPresent {
            showSettings()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window == onboardingWindow {
            UserDefaults.standard.set(true, forKey: "didCompleteOnboarding")
            onboardingWindow = nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSettings() }
        return true
    }

    // MARK: - Setup

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Ruspher")
        image?.isTemplate = true
        item.button?.image = image

        let menu = NSMenu()

        let dictate = NSMenuItem(title: "Диктовать (правый ⌥ или ⌃⌥Space)", action: #selector(toggleDictation), keyEquivalent: "")
        dictate.target = self
        menu.addItem(dictate)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Настройки…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let historyItem = NSMenuItem(title: "История…", action: #selector(openHistory), keyEquivalent: "")
        historyItem.target = self
        menu.addItem(historyItem)

        let copyLast = NSMenuItem(title: "Скопировать последнюю диктовку", action: #selector(copyLastTranscript), keyEquivalent: "")
        copyLast.target = self
        copyLast.isEnabled = false
        menu.addItem(copyLast)
        copyLastItem = copyLast

        let modelItem = NSMenuItem(title: "Модель не загружена", action: nil, keyEquivalent: "")
        modelItem.isEnabled = false
        menu.addItem(modelItem)
        modelStatusItem = modelItem

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Выход", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    private func updateStatusIcon(_ overlayState: OverlayState) {
        let symbol: String
        switch overlayState {
        case .recording: symbol = "mic.fill"
        case .transcribing: symbol = "hourglass"
        case .message: symbol = "waveform"
        case .hidden: symbol = "waveform"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Ruspher")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    private func setupHotkey() {
        // Design previews must not steal the global hotkey from the real app.
        if isPreviewing { return }

        hotkey.onPress = { [weak self] in
            Log.write("hotkey press")
            self?.beginDictation()
        }
        hotkey.onRelease = { [weak self] in
            Log.write("hotkey release")
            self?.endDictation()
        }
        hotkey.onCancel = { [weak self] in
            Log.write("hotkey cancel")
            self?.cancelDictation()
        }
        hotkey.start()

        globalHotkey.onTrigger = { [weak self] in
            Log.write("global hotkey ⌃⌥Space")
            self?.toggleDictation()
        }
        globalHotkey.register()
    }

    private func setupRecorder() {
        recorder.onLevel = { [weak self] level in
            guard let self, self.phase == .recording else { return }
            self.overlay.model.pushLevel(level)
        }
        recorder.onError = { [weak self] message in
            guard let self else { return }
            self.recordingLimitWork?.cancel()
            self.recordingLimitWork = nil
            self.phase = .idle
            self.overlay.message(message, autoHide: 2.5)
        }
    }

    private func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            guard !granted else { return }
            DispatchQueue.main.async {
                self.overlay.message("Нет микрофона", autoHide: 3)
            }
        }

        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        state.axTrusted = trusted
        if !trusted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.showSettings()
                self?.promptAccessibility()
            }
        }
    }

    private func promptAccessibility() {
        let alert = NSAlert()
        alert.messageText = "Ruspher нужен Универсальный доступ"
        alert.informativeText = """
        Без этого не работают глобальный хоткей (правый ⌥) и вставка текста в другие приложения.

        1. Откройте System Settings → Privacy & Security → Accessibility
        2. Включите Ruspher (или добавьте через «+»)
        3. Полностью закройте и снова откройте Ruspher
        """
        alert.addButton(withTitle: "Открыть настройки")
        alert.addButton(withTitle: "Позже")
        if alert.runModal() == .alertFirstButtonReturn {
            openAccessibilitySettings()
        }
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let trusted = TextInserter.isAccessibilityTrusted()
            guard trusted != self.state.axTrusted else { return }
            self.state.axTrusted = trusted
            Log.write("axTrusted changed to \(trusted)")
            if trusted {
                self.hotkey.stop()
                self.hotkey.start()
                self.overlay.message("Доступ выдан", autoHide: 2.5)
            }
        }
    }

    // MARK: - Model

    private func prepareModel() {
        guard ModelManager.shared.isModelPresent else {
            state.modelReady = false
            state.statusText = "Модель не скачана"
            refreshMenu()
            return
        }
        loadModel(at: ModelManager.shared.modelURL)
    }

    private func loadModel(at url: URL) {
        guard !isLoadingModel else { return }
        isLoadingModel = true
        state.statusText = "Загружаю модель…"
        state.modelReady = false
        refreshMenu()

        engine.loadModel(at: url.path) { [weak self] success in
            guard let self else { return }
            self.isLoadingModel = false
            Log.write("model load success=\(success)")
            self.state.modelReady = success
            self.state.statusText = success ? "Модель готова" : "Ошибка загрузки модели"
            self.refreshMenu()
            if !success {
                self.state.lastError = "Не удалось открыть \(url.lastPathComponent)"
                self.overlay.message("Ошибка модели", autoHide: 2.5)
            } else {
                self.showFirstRunHintIfNeeded()
            }
        }
    }

    private func showFirstRunHintIfNeeded() {
        let key = "didShowFirstRunHint"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.overlay.message("Правый ⌥", autoHide: 3.5)
        }
    }

    private func downloadModel() {
        guard !state.modelDownloading else { return }
        state.modelDownloading = true
        state.downloadProgress = 0
        state.lastError = nil
        state.statusText = "Скачиваю модель…"

        ModelManager.shared.onProgress = { [weak self] progress in
            self?.state.downloadProgress = progress
        }
        ModelManager.shared.onFinish = { [weak self] result in
            guard let self else { return }
            self.state.modelDownloading = false
            switch result {
            case .success(let url):
                self.state.statusText = "Скачано, загружаю…"
                self.loadModel(at: url)
            case .failure(let error):
                self.state.statusText = "Ошибка скачивания"
                self.state.lastError = error.localizedDescription
            }
        }

        ModelManager.shared.download()
    }

    private func refreshMenu() {
        modelStatusItem?.title = state.modelReady
            ? "GigaAM-v4 · готова"
            : state.statusText
        copyLastItem?.isEnabled = !lastTranscript.isEmpty
    }

    @objc private func copyLastTranscript() {
        guard !lastTranscript.isEmpty else { return }
        TextInserter.copyToClipboard(lastTranscript)
        overlay.message("Скопировано", autoHide: 1.2)
    }

    // MARK: - Dictation

    @objc private func toggleDictation() {
        switch phase {
        case .idle:
            beginDictation()
        case .recording:
            endDictation()
        case .transcribing:
            break
        }
    }

    private func beginDictation() {
        guard phase == .idle else { return }

        guard state.modelReady else {
            Log.write("begin blocked: modelReady=false modelPresent=\(ModelManager.shared.isModelPresent) engineReady=\(engine.isReady)")
            if !ModelManager.shared.isModelPresent {
                overlay.message("Нет модели", autoHide: 2)
                showSettings()
            } else if !engine.isReady {
                overlay.message("Загрузка…", autoHide: 1.6)
                loadModel(at: ModelManager.shared.modelURL)
            }
            return
        }

        guard state.axTrusted else {
            Log.write("begin blocked: no accessibility")
            overlay.message("Нужен доступ", autoHide: 2.5)
            showSettings()
            return
        }

        Log.write("begin recording")
        phase = .recording
        recordingAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "—"
        recordingStartedAt = Date()
        hitRecordingLimit = false

        haptic(.alignment)
        if state.playSound { NSSound(named: "Pop")?.play() }

        overlay.show(.recording, anchor: CaretLocator.caretRect())
        recorder.start()
        if recorder.isRecording {
            scheduleRecordingLimit()
        }
    }

    private func scheduleRecordingLimit() {
        recordingLimitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .recording else { return }
            Log.write("recording limit reached (\(Int(AudioRecorder.maxRecordingSeconds)) s)")
            self.hitRecordingLimit = true
            self.endDictation()
        }
        recordingLimitWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AudioRecorder.maxRecordingSeconds,
            execute: work
        )
    }

    private func endDictation() {
        guard phase == .recording else { return }
        phase = .transcribing
        recordingLimitWork?.cancel()
        recordingLimitWork = nil

        let samples = recorder.stop()
        let duration = Date().timeIntervalSince(recordingStartedAt ?? Date())
        Log.write("stop recording samples=\(samples.count) duration=\(String(format: "%.1f", duration))")
        haptic(.generic)
        if state.playSound { NSSound(named: "Tink")?.play() }

        guard samples.count > 1_600 else {
            phase = .idle
            overlay.hide()
            return
        }

        overlay.show(.transcribing)

        engine.transcribe(samples) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    self.phase = .idle
                    self.overlay.message("Тишина", autoHide: 1.4)
                    return
                }
                let final = self.state.applyReplacements(to: trimmed)
                Log.write("transcribed chars=\(final.count)")
                self.lastTranscript = final
                self.history.add(text: final, appName: self.recordingAppName, duration: duration)
                self.refreshMenu()

                let inserted = TextInserter.insert(final)
                Log.write("inserted=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
                if !inserted {
                    TextInserter.copyToClipboard(final)
                    self.overlay.message("Текст в буфере", autoHide: 2.5)
                    self.phase = .idle
                    return
                }

                self.phase = .idle
                if self.hitRecordingLimit {
                    let minutes = Int(AudioRecorder.maxRecordingSeconds / 60)
                    self.overlay.message("Лимит записи \(minutes) мин", autoHide: 2.5)
                } else {
                    self.overlay.hide()
                }
            case .failure(let error):
                print("Ruspher: transcription failed: \(error)")
                self.phase = .idle
                self.overlay.message("Ошибка", autoHide: 2.2)
            }
        }
    }

    private func cancelDictation() {
        guard phase == .recording else { return }
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        hitRecordingLimit = false
        recorder.cancel()
        overlay.hide()
        phase = .idle
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    // MARK: - UI actions

    @objc private func openSettings() {
        state.settingsSection = .general
        showSettings()
    }

    @objc private func openHistory() {
        state.settingsSection = .history
        showSettings()
    }

    @objc private func quit() {
        // ggml's Metal teardown asserts in static destructors; exit directly.
        Log.flush()
        fflush(stdout)
        _exit(0)
    }

    private func showSettings() {
        if settingsWindow == nil {
            let view = SettingsRootView(
                state: state,
                history: history,
                onDownload: { [weak self] in self?.downloadModel() },
                onReload: { [weak self] in
                    guard let self else { return }
                    self.loadModel(at: ModelManager.shared.modelURL)
                },
                onCheckPermissions: { [weak self] in self?.checkPermissions() },
                onToggleLaunchAtLogin: { [weak self] enabled in
                    guard let self else { return }
                    let changed = LaunchAtLogin.set(enabled)
                    self.state.launchAtLogin = LaunchAtLogin.isEnabled
                    if !changed {
                        self.state.lastError = "Не удалось изменить автозапуск. Попробуйте перенести Ruspher в /Applications."
                    }
                }
            )

            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Ruspher"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 800, height: 600))
            window.center()
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(
                state: state,
                onDownload: { [weak self] in self?.downloadModel() },
                onCheckPermissions: { [weak self] in self?.checkPermissions() },
                onFinish: { [weak self] in self?.finishOnboarding() }
            )

            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Добро пожаловать в Ruspher"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 640, height: 600))
            window.center()
            window.isReleasedWhenClosed = false
            window.delegate = self
            onboardingWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    private func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: "didCompleteOnboarding")
        onboardingWindow?.close()
        onboardingWindow = nil

        if !ModelManager.shared.isModelPresent {
            showSettings()
        } else if !state.axTrusted {
            checkPermissions()
        } else {
            overlay.message("Правый ⌥", autoHide: 3)
        }
    }

    private func checkPermissions() {
        let trusted = TextInserter.isAccessibilityTrusted(prompt: true)
        state.axTrusted = trusted
        if trusted {
            overlay.message("Доступ есть", autoHide: 1.2)
            return
        }
        promptAccessibility()
    }

    // MARK: - Preview (design tool)

    private func handlePreviewIfNeeded() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--preview"), index + 1 < arguments.count else { return }
        let mode = arguments[index + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.runPreview(mode)
        }
    }

    private func runPreview(_ mode: String) {
        switch mode {
        case "recording":
            overlay.show(.recording)
            previewTimer?.invalidate()
            previewTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                let t = Date().timeIntervalSinceReferenceDate
                let level = Float(0.18 + 0.75 * abs(sin(t * 3.1) * cos(t * 1.7)))
                self?.overlay.model.pushLevel(level)
            }
        case "transcribing":
            overlay.show(.transcribing)
        case "message":
            overlay.message("Пример сообщения", autoHide: 30)
        case "settings":
            showSettings()
        case "onboarding":
            showOnboarding()
        default:
            break
        }
    }
}
