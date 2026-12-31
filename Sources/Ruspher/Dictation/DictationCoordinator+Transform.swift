import Foundation

extension DictationCoordinator {
    func runTranslation(
        _ text: String,
        settings: TranslatorSettings,
        duration: TimeInterval,
        operationID: UUID,
        fallbackToOriginal: Bool
    ) {
        transformRunner.run(
            logPrefix: "translation",
            operation: {
                try await TranslatorService.translate(text, settings: settings)
            },
            onSuccess: { [weak self] translated in
                guard let self, self.activeOperationID == operationID else { return }
                Log.write("translated \(settings.pairLabel) backend=\(settings.backend.rawValue) chars=\(translated.count)")
                self.finishInsertion(
                    text: translated,
                    duration: duration,
                    originalText: text,
                    translationPair: settings.pairLabel,
                    warningMessage: nil
                )
            },
            onCancellation: { [weak self] in
                guard let self, self.activeOperationID == operationID, let context = self.operationContext else { return }
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.model.badgeStyle = .translation
                self.onMenuRefresh()
                self.overlay.hide()
            },
            onFailure: { [weak self] error in
                guard let self, self.activeOperationID == operationID, let context = self.operationContext else { return }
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
                    self.finishOperation(context)
                    self.phase = .idle
                    self.overlay.model.translationBadge = nil
                    self.overlay.model.badgeStyle = .translation
                    self.onMenuRefresh()
                    self.overlay.message(shortError, autoHide: 2.8)
                }
            }
        )
    }

    func runCommand(
        instruction: String,
        selectedText: String?,
        settings: TranslatorSettings,
        duration: TimeInterval,
        operationID: UUID
    ) {
        transformRunner.run(
            logPrefix: "command",
            operation: {
                try await TranslatorService.runCommand(
                    instruction: instruction,
                    selectedText: selectedText,
                    settings: settings
                )
            },
            onSuccess: { [weak self] output in
                guard let self, self.activeOperationID == operationID else { return }
                Log.write("command completed hasSelection=\(selectedText != nil) chars=\(output.count)")
                self.finishInsertion(
                    text: output,
                    duration: duration,
                    originalText: instruction,
                    translationPair: "⌘",
                    warningMessage: nil,
                    preserveFormatting: true
                )
            },
            onCancellation: { [weak self] in
                guard let self, self.activeOperationID == operationID, let context = self.operationContext else { return }
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.model.badgeStyle = .translation
                self.onMenuRefresh()
                self.overlay.hide()
            },
            onFailure: { [weak self] _ in
                guard let self, self.activeOperationID == operationID, let context = self.operationContext else { return }
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.model.badgeStyle = .translation
                self.onMenuRefresh()
                let message = L10n.tr("overlay.command_error")
                self.overlay.message(message, autoHide: 3.0)
            }
        )
    }

    func runPolish(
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
        transformRunner.run(
            logPrefix: "polish",
            operation: {
                let polished = try await TranslatorService.polishText(
                    text,
                    level: level,
                    style: style,
                    appName: appName,
                    settings: settings
                )
                return AppProfile.applyTrailingPeriodRule(polished, strip: stripTrailingPeriod)
            },
            onSuccess: { [weak self] styled in
                guard let self, self.activeOperationID == operationID else { return }
                Log.write("polished level=\(level.rawValue) style=\(style.rawValue) chars=\(styled.count)")
                self.finishInsertion(
                    text: styled,
                    duration: duration,
                    originalText: text,
                    translationPair: nil,
                    warningMessage: nil,
                    autoSpaceOverride: autoSpace,
                    smartCaseOverride: smartCase
                )
            },
            onCancellation: { [weak self] in
                guard let self, self.activeOperationID == operationID, let context = self.operationContext else { return }
                self.finishOperation(context)
                self.phase = .idle
                self.overlay.model.translationBadge = nil
                self.overlay.model.badgeStyle = .translation
                self.onMenuRefresh()
                self.overlay.hide()
            },
            onFailure: { [weak self] _ in
                guard let self, self.activeOperationID == operationID, self.operationContext != nil else { return }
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
        )
    }
}
