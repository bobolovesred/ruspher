import AppKit
import Foundation
import UniformTypeIdentifiers

extension DictationCoordinator {
    /// Re-transcribes a pending clip left behind by a previous crash or forced quit.
    func recoverLastRecording() {
        guard phase == .idle else { return }
        guard state.modelReady else {
            overlay.message(L10n.tr("overlay.no_model"), autoHide: 2.0)
            onOpenSettings(.models)
            return
        }
        let context = beginOperation(kind: .recovery, ownsRecovery: true)
        context.isPendingModelLoad = true
        pendingIdleOperationID = context.id
        let operationID = context.id

        // Read the clip off the main thread; invalidate if anything else starts
        // or the user cancels while loading.
        recovery.loadPending { [weak self] clip in
            guard let self,
                  self.phase == .idle,
                  self.activeOperationID == operationID,
                  self.operationContext === context,
                  self.pendingIdleOperationID == operationID else { return }
            self.pendingIdleOperationID = nil
            context.isPendingModelLoad = false
            guard let clip else {
                self.recovery.clear()
                self.finishOperation(context)
                self.onMenuRefresh()
                return
            }

            self.phase = .transcribing
            self.targetAppName = clip.metadata.appName
            self.onMenuRefresh()
            self.overlay.model.accentHex = self.state.activeModel.accentHex
            self.overlay.model.badgeStyle = .translation
            self.overlay.model.translationBadge = nil
            self.overlay.show(.transcribing, anchor: CaretLocator.caretRect())

            let cancelFlag = CancellationFlag()
            context.asrCancelFlag = cancelFlag
            self.engine.transcribe(clip.samples16k, shouldCancel: { cancelFlag.isCancelled }) { [weak self] result in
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
                    if error is CancellationError {
                        self.finishOperation(context)
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.onMenuRefresh()
                        self.overlay.hide()
                        return
                    }
                    Log.write("recovery transcription failed: \(error.localizedDescription)")
                    self.finishOperation(context)
                    self.phase = .idle
                    self.onMenuRefresh()
                    self.overlay.message(L10n.tr("overlay.error"), autoHide: 2.2)
                }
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
        if phase == .idle {
            overlay.message(L10n.tr("overlay.copied"), autoHide: 1.2)
        }
    }

    func insertTextOrCopy(_ text: String) {
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let formatting = state.effectiveFormatting(for: bundleID)
        TextInserter.insertAsyncWithResult(
            text,
            autoSpace: formatting.autoSpace,
            smartCase: formatting.smartCase,
            protectedTerms: state.protectedCapitalizedTerms
        ) { [weak self] result in
            guard let self else { return }
            Log.write("manual insert=\(result.inserted) axTrusted=\(TextInserter.isAccessibilityTrusted())")
            if result.inserted {
                if self.phase == .idle {
                    self.overlay.message(L10n.tr("overlay.inserted"), autoHide: 1.0)
                }
            } else {
                if !result.copiedToClipboard {
                    TextInserter.copyToClipboard(result.preparedText)
                }
                if self.phase == .idle {
                    self.overlay.message(L10n.tr("overlay.clipboard_fallback"), autoHide: 2.2)
                }
            }
        }
    }

    func translateLastTranscript() {
        guard phase == .idle else { return }
        guard state.settings.translatorEnabled else {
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
        targetAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? targetAppName

        let context = beginOperation(kind: .translateLast, ownsRecovery: false)
        let operationID = context.id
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

        let context = beginOperation(kind: .retranscribe, ownsRecovery: false)
        context.isPendingModelLoad = true
        pendingIdleOperationID = context.id
        let operationID = context.id

        let runTranscription = { [weak self] in
            guard let self,
                  self.phase == .idle,
                  self.activeOperationID == operationID,
                  self.operationContext === context else { return }
            self.pendingIdleOperationID = nil
            context.isPendingModelLoad = false
            self.phase = .transcribing
            self.onMenuRefresh()
            self.overlay.model.accentHex = preset.accentHex
            self.overlay.model.badgeStyle = .translation
            self.overlay.model.translationBadge = nil
            self.overlay.show(.transcribing, anchor: CaretLocator.caretRect())

            let cancelFlag = CancellationFlag()
            context.asrCancelFlag = cancelFlag
            self.engine.transcribe(capture.samples16k, shouldCancel: { cancelFlag.isCancelled }) { [weak self] result in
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
                        self.finishOperation(context)
                        self.phase = .idle
                        self.onMenuRefresh()
                        self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.4)
                        return
                    }
                    let prepared = self.state.applyReplacements(to: trimmed)
                    Log.write("retranscribed model=\(preset.name) chars=\(prepared.count)")
                    self.targetAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? capture.appName
                    self.finishInsertion(
                        text: prepared,
                        duration: capture.duration,
                        originalText: nil,
                        translationPair: nil,
                        warningMessage: nil
                    )
                case .failure(let error):
                    if error is CancellationError {
                        self.finishOperation(context)
                        self.phase = .idle
                        self.overlay.model.translationBadge = nil
                        self.onMenuRefresh()
                        self.overlay.hide()
                        return
                    }
                    Log.write("retranscribe failed model=\(preset.name) error=\(error.localizedDescription)")
                    self.finishOperation(context)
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
                guard let self,
                      self.phase == .idle,
                      self.activeOperationID == operationID,
                      self.operationContext === context,
                      self.pendingIdleOperationID == operationID else { return }
                guard ok else {
                    self.pendingIdleOperationID = nil
                    context.isPendingModelLoad = false
                    self.finishOperation(context)
                    self.onMenuRefresh()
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

        // A hotkey may have started a recording while the modal panel was open.
        guard phase == .idle else {
            Log.write("transcribe file aborted: dictation started while picker open")
            return
        }

        let context = beginOperation(kind: .fileTranscription, ownsRecovery: false)
        let operationID = context.id
        let cancelFlag = CancellationFlag()
        context.fileCancelFlag = cancelFlag
        activeFileCancelFlag = cancelFlag

        phase = .transcribing
        onMenuRefresh()
        overlay.model.accentHex = state.activeModel.accentHex
        overlay.model.badgeStyle = .translation
        overlay.model.translationBadge = nil
        overlay.show(.transcribing, anchor: nil)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let pcmURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ruspher-pcm-\(UUID().uuidString).tmp")
            var totalSamples = 0
            var writer: FileHandle?
            do {
                FileManager.default.createFile(atPath: pcmURL.path, contents: nil)
                guard let handle = try? FileHandle(forWritingTo: pcmURL) else {
                    throw NSError(domain: "Ruspher", code: 2, userInfo: [NSLocalizedDescriptionKey: "temp pcm"])
                }
                writer = handle
                totalSamples = try AudioFile.loadStreaming(
                    url: fileURL,
                    shouldCancel: { cancelFlag.isCancelled }
                ) { chunk in
                    let data = chunk.withUnsafeBufferPointer { Data(buffer: $0) }
                    try handle.write(contentsOf: data)
                }
                try handle.close()
                writer = nil
            } catch {
                try? writer?.close()
                try? FileManager.default.removeItem(at: pcmURL)
                if error is CancellationError {
                    return
                }
                Log.write("audio file load failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    guard self.activeOperationID == operationID, self.operationContext === context else { return }
                    if self.activeFileCancelFlag === cancelFlag { self.activeFileCancelFlag = nil }
                    context.fileCancelFlag = nil
                    self.finishOperation(context)
                    self.phase = .idle
                    self.onMenuRefresh()
                    let message = (error as? AudioFile.AudioFileError)?.errorDescription
                        ?? L10n.tr("overlay.file_transcribe_error")
                    self.overlay.message(message, autoHide: 2.5)
                }
                return
            }

            guard !cancelFlag.isCancelled else {
                try? FileManager.default.removeItem(at: pcmURL)
                return
            }
            let audioDuration = Double(totalSamples) / AudioResampler.targetSampleRate
            guard totalSamples > 0 else {
                try? FileManager.default.removeItem(at: pcmURL)
                DispatchQueue.main.async {
                    guard self.activeOperationID == operationID, self.operationContext === context else { return }
                    if self.activeFileCancelFlag === cancelFlag { self.activeFileCancelFlag = nil }
                    context.fileCancelFlag = nil
                    self.finishOperation(context)
                    self.phase = .idle
                    self.onMenuRefresh()
                    self.overlay.message(L10n.tr("overlay.silence"), autoHide: 1.8)
                }
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.activeOperationID == operationID,
                      self.operationContext === context,
                      !cancelFlag.isCancelled else {
                    try? FileManager.default.removeItem(at: pcmURL)
                    return
                }
                self.engine.transcribeLongAudioFile(
                    pcmURL,
                    sampleCount: totalSamples,
                    shouldCancel: { cancelFlag.isCancelled },
                    onProgress: { fraction in
                        Log.write("file transcription progress=\(Int((fraction * 100).rounded()))%")
                    }
                ) { [weak self] result in
                    try? FileManager.default.removeItem(at: pcmURL)
                    guard let self,
                          self.activeOperationID == operationID,
                          self.operationContext === context else { return }
                    if self.activeFileCancelFlag === cancelFlag { self.activeFileCancelFlag = nil }
                    context.fileCancelFlag = nil
                    self.finishOperation(context)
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
                            self.overlay.hide()
                            return
                        }
                        Log.write("file transcription failed: \(error.localizedDescription)")
                        self.onMenuRefresh()
                        self.overlay.message(L10n.tr("overlay.file_transcribe_error"), autoHide: 2.5)
                    }
                }
            }
        }
    }
}
