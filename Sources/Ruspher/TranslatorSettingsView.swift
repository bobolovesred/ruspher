import SwiftUI
import AppKit
#if canImport(Translation)
import Translation
#endif

struct TranslatorSettingsView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    private var palette: RSPalette { RSPalette(colorScheme: colorScheme) }

    @State private var packStatus: AppleTranslationPackStatus = .unavailableOS
    @State private var isCheckingPack = false
    @State private var downloadMessage: String?
    @State private var testInput = L10n.tr("translator.test.default_input")
    @State private var testOutput = ""
    @State private var testError: String?
    @State private var testDurationMs: Int?
    @State private var isTesting = false

    private var translateComboLabel: String {
        let mod = state.settings.triggerKey == .rightShift ? "⌥" : "⇧"
        return "\(state.settings.triggerKey.shortLabel) + \(mod)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("translator.title"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(palette.ink)
                Text(L10n.tr("translator.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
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
                        Toggle("", isOn: $state.settings.translatorEnabled)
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
                        Picker("", selection: $state.settings.translatorSourceLang) {
                            ForEach(TranslationLanguage.allCases) { lang in
                                Text("\(lang.code) · \(lang.title)").tag(lang)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 150)

                        Button {
                            let oldSource = state.settings.translatorSourceLang
                            state.settings.translatorSourceLang = state.settings.translatorTargetLang
                            state.settings.translatorTargetLang = oldSource
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.tr("translator.swap"))

                        Picker("", selection: $state.settings.translatorTargetLang) {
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
                        Picker("", selection: $state.settings.translatorBackend) {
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

            if state.settings.translatorBackend == .apple {
                appleSection
            } else {
                ollamaHintSection
            }

            testSection
        }
        .task(id: "\(state.settings.translatorSourceLang.rawValue)-\(state.settings.translatorTargetLang.rawValue)-\(state.settings.translatorBackend.rawValue)") {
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
                                source: state.settings.translatorSourceLang,
                                target: state.settings.translatorTargetLang,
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

    private var ollamaHintSection: some View {
        SettingsSectionGroup(
            title: L10n.tr("llm.translator.title"),
            footer: L10n.tr("llm.translator.footer")
        ) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.settings.translatorEndpoint)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(state.settings.translatorModel)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                RSSecondaryButton(title: L10n.tr("llm.open_settings"), compact: true) {
                    state.settingsSection = .llm
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var testSection: some View {
        SettingsSectionGroup(title: L10n.tr("translator.test.title")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField(L10n.tr("translator.test.placeholder"), text: $testInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                    RSPrimaryButton(
                        title: L10n.tr("translator.test.button"),
                        showsProgress: isTesting,
                        isEnabled: !(isTesting || testInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
                        compact: true
                    ) {
                        runTest()
                    }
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
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.surfaceMuted.opacity(palette.isDark ? 0.65 : 0.9))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(palette.border, lineWidth: 1)
                    )
                }
            }
            .padding(14)
        }
    }

    private func refreshPackStatus() async {
        guard state.settings.translatorBackend == .apple else { return }
        isCheckingPack = true
        packStatus = await TranslatorService.checkApplePackStatus(
            from: state.settings.translatorSourceLang,
            to: state.settings.translatorTargetLang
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
        RSPrimaryButton(
            title: L10n.tr("translator.apple.download_pack"),
            showsProgress: isPreparing,
            isEnabled: !isPreparing,
            compact: true
        ) {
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
        }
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
