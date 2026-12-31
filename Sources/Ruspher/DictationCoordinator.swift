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
    var operationContext: OperationContext?
    var pendingIdleOperationID: UUID?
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
        // Callbacks carry the recorder session token: events from a cancelled
        // or replaced recording are ignored so they cannot corrupt a newer one.
        recorder.onLevel = { [weak self] token, level in
            guard let self,
                  self.phase == .recording,
                  self.session?.recordingToken == token else { return }
            self.overlay.model.pushLevel(level)
            if level > 0.04 {
                self.session?.heardVoice = true
                if self.overlay.model.micSilentWarning {
                    self.overlay.model.micSilentWarning = false
                }
            }
        }
        recorder.onError = { [weak self] token, message in
            guard let self,
                  self.phase == .recording,
                  self.session?.recordingToken == token else { return }
            Log.write("recorder error: \(message)")
            self.invalidateOperation()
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

    // MARK: - Operation Token Helpers

    @discardableResult
    func beginOperation(kind: OperationContext.Kind, ownsRecovery: Bool = false) -> OperationContext {
        pendingIdleOperationID = nil
        let context = OperationContext(kind: kind, ownsRecovery: ownsRecovery)
        activeOperationID = context.id
        operationContext = context
        return context
    }

    func invalidateOperation() {
        activeOperationID = UUID()
        operationContext = nil
        pendingIdleOperationID = nil
    }

    func finishOperation(_ context: OperationContext) {
        guard operationContext === context else { return }
        activeOperationID = UUID()
        operationContext = nil
        pendingIdleOperationID = nil
    }

    func isCurrentOperation(_ id: UUID) -> Bool {
        activeOperationID == id && operationContext?.id == id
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
        let context = beginOperation(kind: .dictation)
        let operationID = context.id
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
        onMenuRefresh()

        let shouldDuck = state.settings.duckAudio
        let recordingToken = recorder.start(preferredDeviceUID: state.settings.inputDeviceUID) { [weak self] token, started in
            guard let self,
                  self.phase == .recording,
                  self.activeOperationID == operationID,
                  self.session?.recordingToken == token else { return }
            if started {
                if shouldDuck { self.ducker.duck() }
                self.scheduleRecordingLimit(operationID: operationID)
                self.scheduleSilenceHint(operationID: operationID)
            } else {
                Log.write("recording failed to start")
                self.invalidateOperation()
                self.hotkey.resetLock()
                self.resetActiveRecordingUI()
                self.ducker.restore()
                self.phase = .idle
                if self.overlay.model.state == .recording {
                    self.overlay.hide()
                }
                self.onMenuRefresh()
            }
        }
        self.session?.recordingToken = recordingToken
    }

    func endDictation() {
        guard phase == .recording, let session else { return }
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
        let duration = Date().timeIntervalSince(session.startedAt)
        let hitLimit = session.hitRecordingLimit

        self.session?.translateMode = false
        self.session?.commandMode = false
        self.session?.selectedText = nil

        let kind: OperationContext.Kind
        if shouldCommand {
            kind = .command
        } else if shouldTranslate {
            kind = .translation
        } else {
            kind = .dictation
        }
        let context = beginOperation(kind: kind, ownsRecovery: true)
        context.hitRecordingLimit = hitLimit
        let operationID = context.id
        phase = .transcribing
        onMenuRefresh()

        overlay.model.micSilentWarning = false
        overlay.model.handsFree = false
        overlay.model.recordingStartedAt = nil
        if !shouldTranslate && !shouldCommand {
            overlay.model.translationBadge = nil
        }
        hotkey.resetLock()
        ducker.restore()

        recorder.stop { [weak self] capture in
            guard let self,
                  self.activeOperationID == operationID,
                  self.operationContext === context else { return }
            Log.write("stop recording samples16k=\(capture.samples16k.count) rate=\(Int(capture.sourceSampleRate)) duration=\(String(format: "%.1f", duration))")

            if let error = capture.error {
                Log.write("audio resample failed: \(error.localizedDescription)")
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.onMenuRefresh()
                self.overlay.message(L10n.tr("overlay.mic_error"), autoHide: 2.2)
                return
            }

            // Ignore brief taps (< 250 ms), including the first tap of a double-tap.
            guard capture.durationSeconds > 0.25 else {
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                self.onMenuRefresh()
                return
            }

            let samples = capture.samples16k
            guard samples.count > 1_600 else {
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.hide()
                self.onMenuRefresh()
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

            let cancelFlag = CancellationFlag()
            context.asrCancelFlag = cancelFlag
            self.engine.transcribe(samples, shouldCancel: { cancelFlag.isCancelled }) { [weak self] result in
                guard let self,
                      self.activeOperationID == operationID,
                      self.operationContext === context else { return }
                if context.asrCancelFlag === cancelFlag {
                    context.asrCancelFlag = nil
                }
                switch result {
                case .success(let text):
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        if context.ownsRecovery { self.recovery.clear() }
                        self.finishOperation(context)
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.onMenuRefresh()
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
                    if error is CancellationError {
                        self.finishOperation(context)
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.onMenuRefresh()
                        self.overlay.hide()
                        return
                    }
                    Log.write("transcription failed: \(error.localizedDescription)")
                    self.finishOperation(context)
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.onMenuRefresh()
                    self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
                }
            }
        }
    }

    @discardableResult
    func cancelDictation(allowDuringTranscription: Bool = false) -> Bool {
        if phase == .recording {
            invalidateOperation()
            resetActiveRecordingUI()
            hotkey.resetLock()
            ducker.restore()
            recorder.cancel()
            overlay.hide()
            phase = .idle
            onMenuRefresh()
            return true
        }

        // Cancel an idle-phase async prep (model load for retranscribe or async
        // recovery load) before it starts a transcription.
        if let pendingID = pendingIdleOperationID, activeOperationID == pendingID {
            invalidateOperation()
            transformRunner.cancel()
            onMenuRefresh()
            Log.write("cancelled pending operation")
            return true
        }

        guard allowDuringTranscription else { return false }
        guard phase == .transcribing else { return false }
        let context = operationContext
        guard context != nil || transformRunner.hasActiveTask || activeFileCancelFlag != nil else {
            return false
        }
        invalidateOperation()
        transformRunner.cancel()
        context?.asrCancelFlag?.cancel()
        context?.fileCancelFlag?.cancel()
        activeFileCancelFlag?.cancel()
        activeFileCancelFlag = nil
        if context?.ownsRecovery == true {
            recovery.clear()
        }
        resetActiveRecordingUI()
        overlay.model.badgeStyle = .translation
        overlay.hide()
        phase = .idle
        onMenuRefresh()
        Log.write("cancelled in-flight operation kind=\(String(describing: context?.kind))")
        return true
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
        let operationID = activeOperationID
        guard let context = operationContext, isCurrentOperation(operationID) else { return }

        lastTranscript = final
        lastOriginalTranscript = originalText ?? final
        if context.ownsRecovery {
            recovery.clear()
        }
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
        context.isInsertionInFlight = true
        TextInserter.insertAsyncWithResult(
            final,
            autoSpace: useAutoSpace,
            smartCase: useSmartCase,
            protectedTerms: state.protectedCapitalizedTerms
        ) { [weak self] result in
            guard let self,
                  self.activeOperationID == operationID,
                  self.operationContext === context else { return }
            context.isInsertionInFlight = false
            Log.write("inserted=\(result.inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
            self.finishOperation(context)
            self.phase = .idle
            self.onMenuRefresh()
            if !result.inserted {
                if !result.copiedToClipboard {
                    TextInserter.copyToClipboard(result.preparedText)
                }
                self.overlay.message(L10n.tr("overlay.clipboard_fallback"), autoHide: 2.5)
                return
            }

            if let warningMessage {
                self.overlay.message(warningMessage, autoHide: 3.0)
            } else if context.hitRecordingLimit {
                let minutes = Int(AudioRecorder.maxRecordingSeconds / 60)
                self.overlay.message(L10n.tr("overlay.limit_reached", minutes), autoHide: 2.5)
            } else {
                self.overlay.hide()
            }
        }
    }

    private func scheduleSilenceHint(operationID: UUID) {
        silenceHintWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.phase == .recording,
                  self.activeOperationID == operationID,
                  self.session?.heardVoice == false else { return }
            Log.write("mic silence hint shown")
            self.overlay.model.micSilentWarning = true
        }
        silenceHintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func scheduleRecordingLimit(operationID: UUID) {
        recordingLimitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.phase == .recording,
                  self.activeOperationID == operationID else { return }
            Log.write("recording limit reached (\(Int(AudioRecorder.maxRecordingSeconds)) s)")
            self.session?.hitRecordingLimit = true
            self.operationContext?.hitRecordingLimit = true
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
        session?.recordingToken = nil
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
