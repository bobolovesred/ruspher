import AppKit
import Foundation
import UniformTypeIdentifiers

/// Thread-safe cancellation flag shared with background audio/ASR work.
final class CancellationFlag {
    private let lock = NSLock()
    private var _isCancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCancelled
    }

    func cancel() {
        lock.lock()
        _isCancelled = true
        lock.unlock()
    }
}

/// Owns the dictation lifecycle: recording, silence/duration limits, ASR,
/// translation, re-transcription, file transcription, in-flight cancellation,
/// and short-lived retention of the last captured audio clip.
final class DictationCoordinator {
    enum Phase {
        case idle
        case recording
        case transcribing
    }

    struct LastAudioCapture {
        let samples16k: [Float]
        let duration: TimeInterval
        let appName: String
    }

    private static let lastAudioRetentionSeconds: TimeInterval = 15 * 60

    private let state: AppState
    private let history: HistoryStore
    private let recorder: AudioRecorder
    private let ducker: AudioDucker
    private let engine: TranscriptionEngine
    private let overlay: OverlayController
    private let hotkey: HotkeyMonitor
    private let models: ModelCoordinator
    let recovery = CrashRecoveryStore()

    private let onMenuRefresh: () -> Void
    private let onOpenSettings: (SettingsSection) -> Void
    private let isQuickHistoryVisible: () -> Bool
    private let hideQuickHistory: () -> Void

    private(set) var phase: Phase = .idle
    private(set) var lastTranscript: String = ""
    private(set) var lastOriginalTranscript: String = ""
    private(set) var lastAudioCapture: LastAudioCapture?

    private var lastAudioExpiryWork: DispatchWorkItem?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var recordingAppName = "—"
    private var recordingBundleID: String?
    private var recordingStartedAt: Date?
    private var recordingLimitWork: DispatchWorkItem?
    private var silenceHintWork: DispatchWorkItem?
    private var heardVoiceInRecording = false
    private var hitRecordingLimit = false
    private var dictationTranslateMode = false
    private var dictationCommandMode = false
    private var commandSelectedText: String?

    private var activeOperationID = UUID()
    private var activeTranslationTask: Task<Void, Never>?
    private var activeFileCancelFlag: CancellationFlag?

    var hasLastText: Bool {
        !lastTranscript.isEmpty || !history.entries.isEmpty
    }

    var hasLastAudio: Bool {
        lastAudioCapture != nil
    }

    var hasPendingRecovery: Bool {
        recovery.hasPendingClip
    }

    init(
        state: AppState,
        history: HistoryStore,
        recorder: AudioRecorder,
        ducker: AudioDucker,
        engine: TranscriptionEngine,
        overlay: OverlayController,
        hotkey: HotkeyMonitor,
        models: ModelCoordinator,
        onMenuRefresh: @escaping () -> Void,
        onOpenSettings: @escaping (SettingsSection) -> Void,
        isQuickHistoryVisible: @escaping () -> Bool,
        hideQuickHistory: @escaping () -> Void
    ) {
        self.state = state
        self.history = history
        self.recorder = recorder
        self.ducker = ducker
        self.engine = engine
        self.overlay = overlay
        self.hotkey = hotkey
        self.models = models
        self.onMenuRefresh = onMenuRefresh
        self.onOpenSettings = onOpenSettings
        self.isQuickHistoryVisible = isQuickHistoryVisible
        self.hideQuickHistory = hideQuickHistory
    }

    // MARK: - Setup

    func setupRecorder() {
        recorder.onLevel = { [weak self] level in
            guard let self, self.phase == .recording else { return }
            self.overlay.model.pushLevel(level)
            if level > 0.04 {
                self.heardVoiceInRecording = true
                if self.overlay.model.micSilentWarning {
                    self.overlay.model.micSilentWarning = false
                }
            }
        }
        recorder.onError = { [weak self] message in
            guard let self else { return }
            self.resetActiveRecordingUI()
            self.ducker.restore()
            self.hotkey.resetLock()
            self.phase = .idle
            self.onMenuRefresh()
            self.overlay.message(message, autoHide: 2.5)
        }
    }

    func setupMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            self?.clearLastAudioCapture()
            Log.write("memory pressure: cleared cached audio clip")
        }
        source.resume()
        memoryPressureSource = source
    }

    // MARK: - Last Audio Cache

    private func retainLastAudioCapture(_ capture: LastAudioCapture) {
        lastAudioCapture = capture
        lastAudioExpiryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clearLastAudioCapture()
        }
        lastAudioExpiryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lastAudioRetentionSeconds, execute: work)
    }

    func clearLastAudioCapture() {
        lastAudioExpiryWork?.cancel()
        lastAudioExpiryWork = nil
        guard lastAudioCapture != nil else { return }
        lastAudioCapture = nil
        onMenuRefresh()
    }

    // MARK: - Hotkey Actions

    func handleUpgradeToTranslate() {
        guard phase == .recording, !dictationTranslateMode, !dictationCommandMode, state.translatorEnabled else { return }
        dictationTranslateMode = true
        overlay.model.accentHex = TranslatorService.accentHex
        overlay.model.badgeStyle = .translation
        overlay.model.translationBadge = state.translatorSettings.pairLabel
        haptic(.levelChange)
        Log.write("upgraded active recording to [translate \(state.translatorSettings.pairLabel)]")
    }

    func handleHandsFreeLock() {
        guard phase == .recording else { return }
        Log.write("hotkey hands-free lock")
        overlay.model.handsFree = true
        overlay.model.recordingStartedAt = recordingStartedAt ?? Date()
        haptic(.levelChange)
    }

    func toggleDictation() {
        switch phase {
        case .idle:
            beginDictation(translate: false)
        case .recording:
            endDictation()
        case .transcribing:
            break
        }
    }

    func toggleTranslateDictation() {
        switch phase {
        case .idle:
            guard state.translatorEnabled else {
                overlay.message(L10n.tr("overlay.translator_disabled"), autoHide: 1.8)
                onOpenSettings(.translator)
                return
            }
            beginDictation(translate: true)
        case .recording:
            endDictation()
        case .transcribing:
            break
        }
    }

    func toggleCommandMode() {
        switch phase {
        case .idle:
            beginDictation(translate: false, command: true)
        case .recording:
            endDictation()
        case .transcribing:
            break
        }
    }

    // MARK: - Dictation Lifecycle

    func beginDictation(translate: Bool = false, command: Bool = false) {
        guard phase == .idle else { return }

        guard state.modelReady else {
            Log.write("begin blocked: modelReady=false modelPresent=\(ModelManager.shared.isModelPresent) engineReady=\(engine.isReady)")
            if !ModelManager.shared.isModelPresent {
                overlay.message(L10n.tr("overlay.no_model"), autoHide: 2)
                onOpenSettings(.models)
            } else if !engine.isReady {
                overlay.message(L10n.tr("common.loading"), autoHide: 1.6)
                models.loadModel(state.activeModel, notify: false)
            }
            return
        }

        guard state.axTrusted else {
            Log.write("begin blocked: no accessibility")
            overlay.message(L10n.tr("overlay.need_access"), autoHide: 2.5)
            onOpenSettings(.general)
            return
        }

        dictationTranslateMode = translate && !command
        dictationCommandMode = command
        commandSelectedText = command ? TextInserter.readSelectedText() : nil

        if command {
            let hasSel = commandSelectedText != nil
            Log.write("begin recording [command hasSelection=\(hasSel)]")
        } else {
            Log.write("begin recording\(translate ? " [translate \(state.translatorSettings.pairLabel)]" : "")")
        }
        if isQuickHistoryVisible() {
            hideQuickHistory()
        }
        activeOperationID = UUID()
        phase = .recording
        let frontApp = NSWorkspace.shared.frontmostApplication
        recordingAppName = frontApp?.localizedName ?? "—"
        recordingBundleID = frontApp?.bundleIdentifier
        let startedAt = Date()
        recordingStartedAt = startedAt
        hitRecordingLimit = false

        haptic(.alignment)
        if state.playSound { NSSound(named: "Pop")?.play() }

        if command {
            overlay.model.accentHex = TranslatorService.commandAccentHex
            overlay.model.badgeStyle = .command
            overlay.model.translationBadge = commandSelectedText != nil
                ? L10n.tr("overlay.command_edit")
                : L10n.tr("overlay.command_ask")
        } else {
            overlay.model.accentHex = translate ? TranslatorService.accentHex : state.activeModel.accentHex
            overlay.model.badgeStyle = .translation
            overlay.model.translationBadge = translate ? state.translatorSettings.pairLabel : nil
        }
        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = startedAt
        heardVoiceInRecording = false
        overlay.show(.recording, anchor: CaretLocator.caretRect())

        let shouldDuck = state.duckAudio
        let startToken = startedAt
        recorder.start(preferredDeviceUID: state.inputDeviceUID) { [weak self] started in
            guard let self else { return }
            if started, self.phase == .recording, self.recordingStartedAt == startToken {
                if shouldDuck { self.ducker.duck() }
                self.scheduleRecordingLimit()
                self.scheduleSilenceHint()
            } else if !started {
                self.hotkey.resetLock()
                if self.phase == .recording, self.recordingStartedAt == startToken {
                    self.resetActiveRecordingUI()
                    self.ducker.restore()
                    self.phase = .idle
                    if self.overlay.model.state == .recording {
                        self.overlay.hide()
                    }
                }
            }
        }
    }

    func endDictation() {
        guard phase == .recording else { return }
        let operationID = UUID()
        activeOperationID = operationID
        phase = .transcribing
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        silenceHintWork?.cancel()
        silenceHintWork = nil
        let shouldTranslate = dictationTranslateMode
        let shouldCommand = dictationCommandMode
        let selectedText = commandSelectedText
        let translationSettings = state.translatorSettings
        let targetAppName = recordingAppName
        let formatting = state.effectiveFormatting(for: recordingBundleID)
        dictationTranslateMode = false
        dictationCommandMode = false
        commandSelectedText = nil

        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        if !shouldTranslate && !shouldCommand {
            overlay.model.translationBadge = nil
        }
        hotkey.resetLock()
        ducker.restore()

        let duration = Date().timeIntervalSince(recordingStartedAt ?? Date())
        recorder.stop { [weak self] capture in
            guard let self, self.activeOperationID == operationID else { return }
            Log.write("stop recording samples16k=\(capture.samples16k.count) rate=\(Int(capture.sourceSampleRate)) duration=\(String(format: "%.1f", duration))")

            if let error = capture.error {
                Log.write("audio resample failed: \(error.localizedDescription)")
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.message(L10n.tr("overlay.mic_error"), autoHide: 2.2)
                return
            }

            // Ignore brief taps (< 250 ms), including the first tap of a double-tap.
            guard capture.durationSeconds > 0.25 else {
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                return
            }

            let samples = capture.samples16k
            guard samples.count > 1_600 else {
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                return
            }

            self.retainLastAudioCapture(LastAudioCapture(
                samples16k: samples,
                duration: duration,
                appName: self.recordingAppName
            ))
            // Persist clip to disk while ASR/LLM runs so a crash never loses it.
            self.recovery.save(samples16k: samples, duration: duration, appName: self.recordingAppName)
            self.onMenuRefresh()

            self.haptic(.generic)
            if self.state.playSound { NSSound(named: "Tink")?.play() }
            self.overlay.show(.transcribing)

            self.engine.transcribe(samples) { [weak self] result in
                guard let self, self.activeOperationID == operationID else { return }
                switch result {
                case .success(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        self.recovery.clear()
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.4)
                        return
                    }
                    let prepared = self.state.applyReplacements(to: trimmed)
                    Log.write("transcribed chars=\(prepared.count)")

                    if shouldCommand {
                        self.runCommand(
                            instruction: prepared,
                            selectedText: selectedText,
                            settings: translationSettings,
                            duration: duration,
                            operationID: operationID
                        )
                    } else if shouldTranslate {
                        self.runTranslation(
                            prepared,
                            settings: translationSettings,
                            duration: duration,
                            operationID: operationID,
                            fallbackToOriginal: true
                        )
                    } else if formatting.polishLevel != .off {
                        self.runPolish(
                            prepared,
                            level: formatting.polishLevel,
                            style: formatting.polishStyle,
                            appName: targetAppName,
                            settings: translationSettings,
                            duration: duration,
                            autoSpace: formatting.autoSpace,
                            smartCase: formatting.smartCase,
                            stripTrailingPeriod: formatting.stripTrailingPeriod,
                            operationID: operationID
                        )
                    } else {
                        let styled = AppProfile.applyTrailingPeriodRule(prepared, strip: formatting.stripTrailingPeriod)
                        self.finishInsertion(
                            text: styled,
                            duration: duration,
                            originalText: nil,
                            translationPair: nil,
                            warningMessage: nil,
                            autoSpaceOverride: formatting.autoSpace,
                            smartCaseOverride: formatting.smartCase
                        )
                    }
                case .failure(let error):
                    print("Ruspher: transcription failed: \(error)")
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
                }
            }
        }
    }

    @discardableResult
    func cancelDictation(allowDuringTranscription: Bool = false) -> Bool {
        if phase == .recording {
            activeOperationID = UUID()
            resetActiveRecordingUI()
            hitRecordingLimit = false
            hotkey.resetLock()
            ducker.restore()
            recorder.cancel()
            overlay.hide()
            phase = .idle
            onMenuRefresh()
            return true
        }

        if allowDuringTranscription, phase == .transcribing {
            // Only cancel cancellable in-flight work (translation or file transcription),
            // keeping the overlay/state consistent without touching the clipboard or target field.
            guard activeTranslationTask != nil || activeFileCancelFlag != nil else {
                return false
            }
            activeOperationID = UUID()
            activeTranslationTask?.cancel()
            activeTranslationTask = nil
            activeFileCancelFlag?.cancel()
            activeFileCancelFlag = nil
            recovery.clear()
            hitRecordingLimit = false
            overlay.model.translationBadge = nil
            overlay.model.badgeStyle = .translation
            overlay.hide()
            phase = .idle
            onMenuRefresh()
            Log.write("cancelled in-flight operation")
            return true
        }

        return false
    }

    /// Re-transcribes a pending clip left behind by a previous crash or forced quit.
    func recoverLastRecording() {
        guard phase == .idle else { return }
        guard state.modelReady else {
            overlay.message(L10n.tr("overlay.no_model"), autoHide: 2.0)
            onOpenSettings(.models)
            return
        }
        guard let clip = recovery.loadPending() else {
            recovery.clear()
            onMenuRefresh()
            return
        }

        let operationID = UUID()
        activeOperationID = operationID
        phase = .transcribing
        recordingAppName = clip.metadata.appName
        onMenuRefresh()
        overlay.model.accentHex = state.activeModel.accentHex
        overlay.model.badgeStyle = .translation
        overlay.model.translationBadge = nil
        overlay.show(.transcribing, anchor: CaretLocator.caretRect())

        engine.transcribe(clip.samples16k) { [weak self] result in
            guard let self, self.activeOperationID == operationID else { return }
            switch result {
            case .success(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    self.recovery.clear()
                    self.phase = .idle
                    self.onMenuRefresh()
                    self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.4)
                    return
                }
                let prepared = self.state.applyReplacements(to: trimmed)
                Log.write("recovered recording duration=\(String(format: "%.1f", clip.metadata.duration))s chars=\(prepared.count)")
                self.finishInsertion(
                    text: prepared,
                    duration: clip.metadata.duration,
                    originalText: nil,
                    translationPair: nil,
                    warningMessage: nil
                )
            case .failure(let error):
                Log.write("recovery transcription failed: \(error.localizedDescription)")
                self.phase = .idle
                self.onMenuRefresh()
                self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
            }
        }
    }

    // MARK: - History / Translation / Re-transcription / File Actions

    func pasteLastTranscript() {
        guard phase == .idle else { return }
        let text = !lastTranscript.isEmpty ? lastTranscript : (history.entries.first?.text ?? "")
        guard !text.isEmpty else {
            overlay.message(L10n.tr("overlay.history_empty"), autoHide: 1.4)
            return
        }
        insertTextOrCopy(text)
    }

    func copyLastTranscript() {
        let text = !lastTranscript.isEmpty ? lastTranscript : (history.entries.first?.text ?? "")
        guard !text.isEmpty else { return }
        TextInserter.copyToClipboard(text)
        overlay.message(L10n.tr("overlay.copied"), autoHide: 1.2)
    }

    func insertTextOrCopy(_ text: String) {
        TextInserter.insertAsync(
            text,
            autoSpace: state.autoSpace,
            smartCase: state.smartCase,
            protectedTerms: state.protectedCapitalizedTerms
        ) { [weak self] inserted in
            guard let self else { return }
            Log.write("manual insert=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
            if inserted {
                self.overlay.message(L10n.tr("overlay.inserted"), autoHide: 1.0)
            } else {
                TextInserter.copyToClipboard(text)
                self.overlay.message(L10n.tr("overlay.clipboard_fallback"), autoHide: 2.2)
            }
        }
    }

    func translateLastTranscript() {
        guard phase == .idle else { return }
        guard state.translatorEnabled else {
            overlay.message(L10n.tr("overlay.translator_disabled"), autoHide: 1.8)
            onOpenSettings(.translator)
            return
        }

        let sourceText: String
        if !lastOriginalTranscript.isEmpty {
            sourceText = lastOriginalTranscript
        } else if !lastTranscript.isEmpty {
            sourceText = lastTranscript
        } else if let latest = history.entries.first {
            sourceText = latest.originalText ?? latest.text
        } else {
            overlay.message(L10n.tr("overlay.history_empty"), autoHide: 1.4)
            return
        }

        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let settings = state.translatorSettings
        let duration = lastAudioCapture?.duration ?? history.entries.first?.duration ?? 0
        recordingAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? recordingAppName

        let operationID = UUID()
        activeOperationID = operationID
        phase = .transcribing
        onMenuRefresh()
        overlay.model.accentHex = TranslatorService.accentHex
        overlay.model.badgeStyle = .translation
        overlay.model.translationBadge = settings.pairLabel
        overlay.show(.transcribing, anchor: CaretLocator.caretRect())

        runTranslation(
            trimmed,
            settings: settings,
            duration: duration,
            operationID: operationID,
            fallbackToOriginal: false
        )
    }

    func retranscribeLast(withModelID modelID: String) {
        guard phase == .idle,
              let capture = lastAudioCapture,
              let preset = state.models.first(where: { $0.id == modelID }),
              ModelManager.shared.isPresent(preset) else { return }

        let runTranscription = { [weak self] in
            guard let self else { return }
            let operationID = UUID()
            self.activeOperationID = operationID
            self.phase = .transcribing
            self.onMenuRefresh()
            self.overlay.model.accentHex = preset.accentHex
            self.overlay.model.translationBadge = nil
            self.overlay.show(.transcribing, anchor: CaretLocator.caretRect())

            self.engine.transcribe(capture.samples16k) { [weak self] result in
                guard let self, self.activeOperationID == operationID else { return }
                switch result {
                case .success(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        self.phase = .idle
                        self.onMenuRefresh()
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.4)
                        return
                    }
                    let prepared = self.state.applyReplacements(to: trimmed)
                    Log.write("retranscribed model=\(preset.name) chars=\(prepared.count)")
                    self.recordingAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? capture.appName
                    self.finishInsertion(
                        text: prepared,
                        duration: capture.duration,
                        originalText: nil,
                        translationPair: nil,
                        warningMessage: nil
                    )
                case .failure(let error):
                    Log.write("retranscribe failed model=\(preset.name) error=\(error.localizedDescription)")
                    self.phase = .idle
                    self.onMenuRefresh()
                    self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
                }
            }
        }

        if preset.id == state.activeModelID && state.modelReady {
            runTranscription()
        } else {
            models.selectAndLoadModel(preset, notify: false) { [weak self] ok in
                guard ok else {
                    self?.onMenuRefresh()
                    return
                }
                runTranscription()
            }
        }
    }

    func transcribeAudioFile() {
        guard phase == .idle else {
            overlay.message(L10n.tr("overlay.finish_dictation"), autoHide: 1.8)
            return
        }
        guard state.modelReady else {
            overlay.message(L10n.tr("overlay.no_model"), autoHide: 2.0)
            onOpenSettings(.models)
            return
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let fileURL = panel.url else { return }

        let operationID = UUID()
        let cancelFlag = CancellationFlag()
        activeOperationID = operationID
        activeFileCancelFlag = cancelFlag

        phase = .transcribing
        onMenuRefresh()
        overlay.model.accentHex = state.activeModel.accentHex
        overlay.model.translationBadge = nil
        overlay.show(.transcribing, anchor: nil)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let samples = try AudioFile.load(url: fileURL, shouldCancel: { cancelFlag.isCancelled })
                let audioDuration = Double(samples.count) / AudioResampler.targetSampleRate
                guard !cancelFlag.isCancelled else { return }
                guard !samples.isEmpty else {
                    DispatchQueue.main.async {
                        guard self.activeOperationID == operationID else { return }
                        self.activeFileCancelFlag = nil
                        self.phase = .idle
                        self.onMenuRefresh()
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.8)
                    }
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activeOperationID == operationID, !cancelFlag.isCancelled else { return }
                    self.engine.transcribeLongAudio(
                        samples,
                        shouldCancel: { cancelFlag.isCancelled },
                        onProgress: { fraction in
                            Log.write("file transcription progress=\(Int((fraction * 100).rounded()))%")
                        }
                    ) { [weak self] result in
                        guard let self, self.activeOperationID == operationID else { return }
                        self.activeFileCancelFlag = nil
                        self.phase = .idle
                        switch result {
                        case .success(let text):
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else {
                                self.onMenuRefresh()
                                self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.6)
                                return
                            }
                            let prepared = self.state.applyReplacements(to: trimmed)
                            self.lastTranscript = prepared
                            self.lastOriginalTranscript = prepared
                            self.history.add(
                                text: prepared,
                                appName: fileURL.lastPathComponent,
                                duration: audioDuration
                            )
                            TextInserter.copyToClipboard(prepared)
                            self.onMenuRefresh()
                            self.overlay.message(L10n.tr("overlay.file_transcribed_copied"), autoHide: 2.4)
                            Log.write("file transcribed name=\(fileURL.lastPathComponent) duration=\(String(format: "%.1f", audioDuration))s chars=\(prepared.count)")
                        case .failure(let error):
                            if error is CancellationError {
                                self.onMenuRefresh()
                                return
                            }
                            Log.write("file transcription failed: \(error.localizedDescription)")
                            self.onMenuRefresh()
                            self.overlay.message(L10n.tr("overlay.file_transcribe_error"), autoHide: 2.5)
                        }
                    }
                }
            } catch {
                if error is CancellationError {
                    return
                }
                Log.write("audio file load failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    guard self.activeOperationID == operationID else { return }
                    self.activeFileCancelFlag = nil
                    self.phase = .idle
                    self.onMenuRefresh()
                    let message = (error as? AudioFile.AudioFileError)?.errorDescription
                        ?? L10n.tr("overlay.file_transcribe_error")
                    self.overlay.message(message, autoHide: 2.5)
                }
            }
        }
    }

    // MARK: - Helpers

    private func runTranslation(
        _ text: String,
        settings: TranslatorSettings,
        duration: TimeInterval,
        operationID: UUID,
        fallbackToOriginal: Bool
    ) {
        activeTranslationTask?.cancel()
        activeTranslationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let translated = try await TranslatorService.translate(text, settings: settings)
                try Task.checkCancellation()
                Log.write("translated \(settings.pairLabel) backend=\(settings.backend.rawValue) chars=\(translated.count)")
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.finishInsertion(
                        text: translated,
                        duration: duration,
                        originalText: text,
                        translationPair: settings.pairLabel,
                        warningMessage: nil
                    )
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.onMenuRefresh()
                    self.overlay.hide()
                }
            } catch {
                let nsError = error as NSError
                Log.write("translation failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    let shortError = (error as? TranslatorError).map { _ in error.localizedDescription }
                        ?? L10n.tr("overlay.translation_error")
                    if fallbackToOriginal {
                        self.finishInsertion(
                            text: text,
                            duration: duration,
                            originalText: nil,
                            translationPair: nil,
                            warningMessage: shortError
                        )
                    } else {
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.onMenuRefresh()
                        self.overlay.message(shortError, autoHide: 2.8)
                    }
                }
            }
        }
    }

    private func runCommand(
        instruction: String,
        selectedText: String?,
        settings: TranslatorSettings,
        duration: TimeInterval,
        operationID: UUID
    ) {
        activeTranslationTask?.cancel()
        activeTranslationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let output = try await TranslatorService.runCommand(
                    instruction: instruction,
                    selectedText: selectedText,
                    settings: settings
                )
                try Task.checkCancellation()
                Log.write("command completed hasSelection=\(selectedText != nil) chars=\(output.count)")
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.finishInsertion(
                        text: output,
                        duration: duration,
                        originalText: instruction,
                        translationPair: "⌘",
                        warningMessage: nil,
                        preserveFormatting: true
                    )
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.overlay.model.badgeStyle = .translation
                    self.onMenuRefresh()
                    self.overlay.hide()
                }
            } catch {
                let nsError = error as NSError
                Log.write("command failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.overlay.model.badgeStyle = .translation
                    self.onMenuRefresh()
                    let message = L10n.tr("overlay.command_error")
                    self.overlay.message(message, autoHide: 3.0)
                }
            }
        }
    }

    private func runPolish(
        _ text: String,
        level: PolishLevel,
        style: PolishStyle,
        appName: String,
        settings: TranslatorSettings,
        duration: TimeInterval,
        autoSpace: Bool,
        smartCase: Bool,
        stripTrailingPeriod: Bool,
        operationID: UUID
    ) {
        activeTranslationTask?.cancel()
        activeTranslationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let polished = try await TranslatorService.polishText(
                    text,
                    level: level,
                    style: style,
                    appName: appName,
                    settings: settings
                )
                try Task.checkCancellation()
                let styled = AppProfile.applyTrailingPeriodRule(polished, strip: stripTrailingPeriod)
                Log.write("polished level=\(level.rawValue) style=\(style.rawValue) chars=\(styled.count)")
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.finishInsertion(
                        text: styled,
                        duration: duration,
                        originalText: text,
                        translationPair: nil,
                        warningMessage: nil,
                        autoSpaceOverride: autoSpace,
                        smartCaseOverride: smartCase
                    )
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.overlay.model.badgeStyle = .translation
                    self.onMenuRefresh()
                    self.overlay.hide()
                }
            } catch {
                let nsError = error as NSError
                Log.write("polish failed: \(nsError.domain)#\(nsError.code) \(nsError.localizedDescription)")
                await MainActor.run {
                    guard self.activeOperationID == operationID else { return }
                    self.activeTranslationTask = nil
                    let styled = AppProfile.applyTrailingPeriodRule(text, strip: stripTrailingPeriod)
                    self.finishInsertion(
                        text: styled,
                        duration: duration,
                        originalText: nil,
                        translationPair: nil,
                        warningMessage: L10n.tr("overlay.polish_fallback"),
                        autoSpaceOverride: autoSpace,
                        smartCaseOverride: smartCase
                    )
                }
            }
        }
    }

    private func finishInsertion(
        text final: String,
        duration: TimeInterval,
        originalText: String?,
        translationPair: String?,
        warningMessage: String?,
        preserveFormatting: Bool = false,
        autoSpaceOverride: Bool? = nil,
        smartCaseOverride: Bool? = nil
    ) {
        lastTranscript = final
        lastOriginalTranscript = originalText ?? final
        recovery.clear()
        history.add(
            text: final,
            appName: recordingAppName,
            duration: duration,
            originalText: originalText,
            translationPair: translationPair
        )
        onMenuRefresh()
        overlay.model.translationBadge = nil
        overlay.model.badgeStyle = .translation

        let useAutoSpace = preserveFormatting ? false : (autoSpaceOverride ?? state.autoSpace)
        let useSmartCase = preserveFormatting ? false : (smartCaseOverride ?? state.smartCase)
        TextInserter.insertAsync(
            final,
            autoSpace: useAutoSpace,
            smartCase: useSmartCase,
            protectedTerms: state.protectedCapitalizedTerms
        ) { [weak self] inserted in
            guard let self else { return }
            Log.write("inserted=\(inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
            if !inserted {
                TextInserter.copyToClipboard(final)
                self.overlay.message(L10n.tr("overlay.clipboard_fallback"), autoHide: 2.5)
                self.phase = .idle
                self.onMenuRefresh()
                return
            }

            self.phase = .idle
            self.onMenuRefresh()
            if let warningMessage {
                self.overlay.message(warningMessage, autoHide: 3.0)
            } else if self.hitRecordingLimit {
                let minutes = Int(AudioRecorder.maxRecordingSeconds / 60)
                self.overlay.message(L10n.tr("overlay.limit_reached", minutes), autoHide: 2.5)
            } else {
                self.overlay.hide()
            }
        }
    }

    private func scheduleSilenceHint() {
        silenceHintWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .recording, !self.heardVoiceInRecording else { return }
            Log.write("mic silence hint shown")
            self.overlay.model.micSilentWarning = true
        }
        silenceHintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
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

    private func resetActiveRecordingUI() {
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        silenceHintWork?.cancel()
        silenceHintWork = nil
        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        overlay.model.translationBadge = nil
        overlay.model.badgeStyle = .translation
        dictationTranslateMode = false
        dictationCommandMode = false
        commandSelectedText = nil
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
