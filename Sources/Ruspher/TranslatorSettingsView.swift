import SwiftUI
import AppKit
#if canImport(Translation)
import Translation
#endif

struct TranslatorSettingsView: View {
    @ObservedObject var state: AppState

    @State private var packStatus: AppleTranslationPackStatus = .unavailableOS
    @State private var isCheckingPack = false
    @State private var downloadMessage: String?
    @State private var testInput = L10n.tr("translator.test.default_input")
    @State private var testOutput = ""
    @State private var testError: String?
    @State private var testDurationMs: Int?
    @State private var isTesting = false

    private var translateComboLabel: String {
        let mod = state.triggerKey == .rightShift ? "⌥" : "⇧"
        return "\(state.triggerKey.shortLabel) + \(mod)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("translator.title"))
                    .font(.system(size: 22, weight: .bold))
                Text(L10n.tr("translator.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            SettingsSectionGroup(
                title: L10n.tr("translator.mode.title"),
                footer: L10n.tr("translator.mode.footer", translateComboLabel)
            ) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.tr("translator.enable"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.translatorEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack(spacing: 10) {
                        Text(L10n.tr("translator.pair"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $state.translatorSourceLang) {
                            ForEach(TranslationLanguage.allCases) { lang in
                                Text("\(lang.code) · \(lang.title)").tag(lang)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 150)

                        Button {
                            let oldSource = state.translatorSourceLang
                            state.translatorSourceLang = state.translatorTargetLang
                            state.translatorTargetLang = oldSource
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.tr("translator.swap"))

                        Picker("", selection: $state.translatorTargetLang) {
                            ForEach(TranslationLanguage.allCases) { lang in
                                Text("\(lang.code) · \(lang.title)").tag(lang)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 150)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("translator.engine"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $state.translatorBackend) {
                            ForEach(TranslationBackend.allCases) { backend in
                                Text(backend.title).tag(backend)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 260)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            if state.translatorBackend == .apple {
                appleSection
            } else {
                ollamaSection
            }

            testSection
        }
        .task(id: "\(state.translatorSourceLang.rawValue)-\(state.translatorTargetLang.rawValue)-\(state.translatorBackend.rawValue)") {
            downloadMessage = nil
            await refreshPackStatus()
        }
    }

    private var appleSection: some View {
        let dotColor: Color = {
            switch packStatus {
            case .installed: return .green
            case .needsDownload: return .orange
            case .unsupported, .unavailableOS: return .red
            }
        }()

        let statusText: String = {
            if isCheckingPack { return L10n.tr("translator.apple.checking") }
            switch packStatus {
            case .installed:
                return L10n.tr("translator.apple.installed", state.translatorSettings.pairLabel)
            case .needsDownload:
                return L10n.tr("translator.apple.needs_download", state.translatorSettings.pairLabel)
            case .unsupported:
                return L10n.tr("translator.apple.unsupported", state.translatorSettings.pairLabel)
            case .unavailableOS:
                return L10n.tr("translator.apple.unavailable_os")
            }
        }()

        return SettingsSectionGroup(
            title: "Apple Translation",
            footer: L10n.tr("translator.apple.footer")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                    Text(statusText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if packStatus == .needsDownload {
                        #if canImport(Translation)
                        if #available(macOS 15.0, *) {
                            ApplePackDownloadButton(
                                source: state.translatorSourceLang,
                                target: state.translatorTargetLang,
                                onStatusMessage: { msg in
                                    downloadMessage = msg
                                },
                                onCompleted: {
                                    Task { await refreshPackStatus() }
                                }
                            )
                        }
                        #endif
                        Button(L10n.tr("translator.apple.open_settings")) {
                            openTranslationLanguageSettings()
                        }
                        .controlSize(.small)
                    } else {
                        Button {
                            Task { await refreshPackStatus() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.tr("translator.apple.recheck"))
                    }
                }

                if let downloadMessage {
                    Text(downloadMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func openTranslationLanguageSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Localization-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.international"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    private var ollamaSection: some View {
        SettingsSectionGroup(
            title: "Ollama / OpenAI-compatible",
            footer: L10n.tr("translator.ollama.footer")
        ) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Endpoint")
                        .font(.system(size: 13))
                        .frame(width: 72, alignment: .leading)
                    TextField(TranslatorSettings.defaultEndpoint, text: $state.translatorEndpoint)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().padding(.leading, 14)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(L10n.tr("translator.ollama.model"))
                            .font(.system(size: 13))
                            .frame(width: 72, alignment: .leading)
                        TextField(TranslatorSettings.defaultModel, text: $state.translatorModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    HStack(spacing: 6) {
                        Text(L10n.tr("translator.ollama.presets"))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        ForEach(TranslatorSettings.modelPresets, id: \.self) { preset in
                            Button(preset) {
                                state.translatorModel = preset
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(.leading, 82)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().padding(.leading, 14)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("API key")
                            .font(.system(size: 13))
                            .frame(width: 72, alignment: .leading)
                        SecureField(L10n.tr("translator.ollama.api_key_placeholder"), text: $state.translatorAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    if TranslatorService.isInsecureRemoteEndpoint(
                        endpoint: state.translatorEndpoint,
                        apiKey: state.translatorAPIKey
                    ) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text(L10n.tr("translator.ollama.insecure_http_warning"))
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 82)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    private var testSection: some View {
        SettingsSectionGroup(title: L10n.tr("translator.test.title")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField(L10n.tr("translator.test.placeholder"), text: $testInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                    Button {
                        runTest()
                    } label: {
                        if isTesting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(L10n.tr("translator.test.button"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isTesting || testInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let testError {
                    Text(testError)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !testOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(testOutput)
                            .font(.system(size: 13, weight: .medium))
                            .textSelection(.enabled)
                        if let ms = testDurationMs {
                            Text(L10n.tr("translator.test.ms", state.translatorSettings.pairLabel, ms))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                }
            }
            .padding(14)
        }
    }

    private func refreshPackStatus() async {
        guard state.translatorBackend == .apple else { return }
        isCheckingPack = true
        packStatus = await TranslatorService.checkApplePackStatus(
            from: state.translatorSourceLang,
            to: state.translatorTargetLang
        )
        isCheckingPack = false
    }

    private func runTest() {
        testError = nil
        testOutput = ""
        testDurationMs = nil
        isTesting = true
        let settings = state.translatorSettings
        let phrase = testInput
        let started = CFAbsoluteTimeGetCurrent()

        Task {
            do {
                let result = try await TranslatorService.translate(phrase, settings: settings)
                let elapsed = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
                await MainActor.run {
                    testOutput = result
                    testDurationMs = elapsed
                    isTesting = false
                }
            } catch {
                await MainActor.run {
                    testError = error.localizedDescription
                    isTesting = false
                }
            }
        }
    }
}

#if canImport(Translation)
@available(macOS 15.0, *)
private struct ApplePackDownloadButton: View {
    let source: TranslationLanguage
    let target: TranslationLanguage
    var onStatusMessage: (String?) -> Void
    var onCompleted: () -> Void

    @State private var configuration: TranslationSession.Configuration?
    @State private var isPreparing = false

    var body: some View {
        Button {
            isPreparing = true
            onStatusMessage(L10n.tr("translator.apple.requesting", "\(source.code) → \(target.code)"))
            Log.write("translation pack download requested \(source.rawValue)->\(target.rawValue)")
            if configuration == nil {
                configuration = TranslationSession.Configuration(
                    source: source.localeLanguage,
                    target: target.localeLanguage
                )
            } else {
                configuration?.invalidate()
            }
        } label: {
            if isPreparing {
                ProgressView().controlSize(.mini)
            } else {
                Text(L10n.tr("translator.apple.download_pack"))
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(isPreparing)
        .translationTask(configuration) { session in
            Log.write("translation pack task started \(source.rawValue)->\(target.rawValue)")
            do {
                try await session.prepareTranslation()
                Log.write("translation pack prepared \(source.rawValue)->\(target.rawValue)")
                await MainActor.run {
                    isPreparing = false
                    onStatusMessage(L10n.tr("translator.apple.pack_ready", "\(source.code) → \(target.code)"))
                    onCompleted()
                }
            } catch {
                Log.write("translation pack prepare failed: \(error.localizedDescription)")
                await MainActor.run {
                    isPreparing = false
                    onStatusMessage(L10n.tr("translator.apple.pack_failed", error.localizedDescription))
                    onCompleted()
                }
            }
        }
    }
}
#endif
