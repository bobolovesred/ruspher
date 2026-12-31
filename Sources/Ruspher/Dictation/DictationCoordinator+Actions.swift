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
        guard let clip = recovery.loadPending() else {
            recovery.clear()
            onMenuRefresh()
            return
        }

        let operationID = UUID()
        activeOperationID = operationID
        phase = .transcribing
        targetAppName = clip.metadata.appName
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
            autoSpace: state.settings.autoSpace,
            smartCase: state.settings.smartCase,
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
                    self.targetAppName = NSWorkspace.shared.frontmostApplication?.localizedName ?? capture.appName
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
}
