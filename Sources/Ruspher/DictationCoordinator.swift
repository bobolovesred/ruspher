import AppKit
import Foundation
import UniformTypeIdentifiers

/// Owns the dictation lifecycle: recording, silence/duration limits, ASR,
/// translation, re-transcription, file transcription, in-flight cancellation,
/// and short-lived retention of the last captured audio clip.
final class DictationCoordinator {
    enum Phase {
        case idle
        case recording
        case transcribing
    }

    let state: AppState
    let history: HistoryStore
    let recorder: AudioRecorder
    let ducker: AudioDucker
    let engine: TranscriptionEngine
    let overlay: OverlayController
    let hotkey: HotkeyMonitor
    let models: ModelCoordinator
    let recovery = CrashRecoveryStore()

    let audioRetention = AudioClipRetention()
    let transformRunner = TextTransformRunner()

    let onMenuRefresh: () -> Void
    let onOpenSettings: (SettingsSection) -> Void
    let isQuickHistoryVisible: () -> Bool
    let hideQuickHistory: () -> Void

    var phase: Phase = .idle
    var lastTranscript: String = ""
    var lastOriginalTranscript: String = ""

    var lastAudioCapture: LastAudioCapture? { audioRetention.capture }

    private var recordingLimitWork: DispatchWorkItem?
    private var silenceHintWork: DispatchWorkItem?
    var session: RecordingSession?
    var targetAppName = "—"

    var activeOperationID = UUID()
    var activeFileCancelFlag: CancellationFlag?

    var hasLastText: Bool {
        !lastTranscript.isEmpty || !history.entries.isEmpty
    }

    var hasLastAudio: Bool {
        audioRetention.hasCapture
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
        audioRetention.onClear = { [weak self] in
            self?.onMenuRefresh()
        }
    }

    // MARK: - Setup

    func setupRecorder() {
        recorder.onLevel = { [weak self] level in
            guard let self, self.phase == .recording else { return }
            self.overlay.model.pushLevel(level)
            if level > 0.04 {
                self.session?.heardVoice = true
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
        audioRetention.installMemoryPressureHandler()
    }

    func clearLastAudioCapture() {
        audioRetention.clear()
    }

    // MARK: - Hotkey Actions

    func handleUpgradeToTranslate() {
        guard phase == .recording, let session, !session.translateMode, !session.commandMode, state.settings.translatorEnabled else { return }
        self.session?.translateMode = true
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
        overlay.model.recordingStartedAt = session?.startedAt ?? Date()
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
            guard state.settings.translatorEnabled else {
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

        let translateMode = translate && !command
        let selectedText = command ? TextInserter.readSelectedText() : nil

        if command {
            let hasSel = selectedText != nil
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
        let appName = frontApp?.localizedName ?? "—"
        targetAppName = appName
        let startedAt = Date()
        session = RecordingSession(
            startedAt: startedAt,
            appName: appName,
            bundleID: frontApp?.bundleIdentifier,
            translateMode: translateMode,
            commandMode: command,
            selectedText: selectedText
        )

        haptic(.alignment)
        if state.settings.playSound { NSSound(named: "Pop")?.play() }

        if command {
            overlay.model.accentHex = TranslatorService.commandAccentHex
            overlay.model.badgeStyle = .command
            overlay.model.translationBadge = selectedText != nil
                ? L10n.tr("overlay.command_edit")
                : L10n.tr("overlay.command_ask")
        } else {
            overlay.model.accentHex = translateMode ? TranslatorService.accentHex : state.activeModel.accentHex
            overlay.model.badgeStyle = .translation
            overlay.model.translationBadge = translateMode ? state.translatorSettings.pairLabel : nil
        }
        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = startedAt
        overlay.show(.recording, anchor: CaretLocator.caretRect())

        let shouldDuck = state.settings.duckAudio
        let startToken = startedAt
        recorder.start(preferredDeviceUID: state.settings.inputDeviceUID) { [weak self] started in
            guard let self else { return }
            if started, self.phase == .recording, self.session?.startedAt == startToken {
                if shouldDuck { self.ducker.duck() }
                self.scheduleRecordingLimit()
                self.scheduleSilenceHint()
            } else if !started {
                self.hotkey.resetLock()
                if self.phase == .recording, self.session?.startedAt == startToken {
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
        guard phase == .recording, let session else { return }
        let operationID = UUID()
        activeOperationID = operationID
        phase = .transcribing
        recordingLimitWork?.cancel()
        recordingLimitWork = nil
        silenceHintWork?.cancel()
        silenceHintWork = nil
        let shouldTranslate = session.translateMode
        let shouldCommand = session.commandMode
        let selectedText = session.selectedText
        let translationSettings = state.translatorSettings
        let targetAppName = session.appName
        let formatting = state.effectiveFormatting(for: session.bundleID)
        self.session?.translateMode = false
        self.session?.commandMode = false
        self.session?.selectedText = nil

        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        if !shouldTranslate && !shouldCommand {
            overlay.model.translationBadge = nil
        }
        hotkey.resetLock()
        ducker.restore()

        let duration = Date().timeIntervalSince(session.startedAt)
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

            self.audioRetention.retain(LastAudioCapture(
                samples16k: samples,
                duration: duration,
                appName: self.targetAppName
            ))
            // Persist clip to disk while ASR/LLM runs so a crash never loses it.
            self.recovery.save(samples16k: samples, duration: duration, appName: self.targetAppName)
            self.onMenuRefresh()

            self.haptic(.generic)
            if self.state.settings.playSound { NSSound(named: "Tink")?.play() }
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
            guard transformRunner.hasActiveTask || activeFileCancelFlag != nil else {
                return false
            }
            activeOperationID = UUID()
            transformRunner.cancel()
            activeFileCancelFlag?.cancel()
            activeFileCancelFlag = nil
            recovery.clear()
            session?.hitRecordingLimit = false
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

    // MARK: - Helpers

    func finishInsertion(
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
            appName: targetAppName,
            duration: duration,
            originalText: originalText,
            translationPair: translationPair
        )
        onMenuRefresh()
        overlay.model.translationBadge = nil
        overlay.model.badgeStyle = .translation

        let useAutoSpace = preserveFormatting ? false : (autoSpaceOverride ?? state.settings.autoSpace)
        let useSmartCase = preserveFormatting ? false : (smartCaseOverride ?? state.settings.smartCase)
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
            } else if self.session?.hitRecordingLimit == true {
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
            guard let self, self.phase == .recording, self.session?.heardVoice == false else { return }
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
            self.session?.hitRecordingLimit = true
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
        session?.translateMode = false
        session?.commandMode = false
        session?.selectedText = nil
        session?.heardVoice = false
        session?.hitRecordingLimit = false
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
