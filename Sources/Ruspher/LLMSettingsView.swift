import SwiftUI
import AppKit

private struct LLMModel: Decodable, Identifiable, Equatable {
    let id: String
    let name: String?
}

private struct LLMModelListResponse: Decodable {
    let data: [LLMModel]
}

struct LLMSettingsView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var availableModels: [LLMModel] = []
    @State private var modelSearch = ""
    @State private var isLoadingModels = false
    @State private var modelListError: String?
    @State private var reloadToken = 0
    @State private var lastManualReloadToken = 0
    @State private var fetchGeneration = 0

    private var isOpenRouter: Bool {
        state.settings.translatorEndpoint.lowercased().contains("openrouter.ai")
    }

    private var modelPresets: [String] {
        isOpenRouter ? TranslatorSettings.openRouterModelPresets : TranslatorSettings.modelPresets
    }

    private var filteredModels: [LLMModel] {
        let query = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return availableModels }
        return availableModels.filter { model in
            model.id.lowercased().contains(query)
                || (model.name?.lowercased().contains(query) ?? false)
        }
    }

    private var modelsURL: URL? {
        let raw = state.settings.translatorEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = raw.range(of: "/chat/completions", options: [.backwards, .caseInsensitive]) {
            return URL(string: String(raw[..<range.lowerBound]) + "/models")
        }
        guard !raw.isEmpty else { return nil }
        return URL(string: raw.hasSuffix("/") ? raw + "models" : raw + "/models")
    }

    private var shouldAutoFetchModels: Bool {
        let raw = state.settings.translatorEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return false }
        let key = state.translatorAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            if raw.caseInsensitiveCompare(TranslatorSettings.defaultEndpoint) == .orderedSame {
                return false
            }
            if isOpenRouter {
                return false
            }
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("llm.title"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(RSPalette(colorScheme: colorScheme).ink)
                Text(L10n.tr("llm.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(RSPalette(colorScheme: colorScheme).muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsSectionGroup(
                title: L10n.tr("llm.server.title"),
                footer: L10n.tr("llm.footer")
            ) {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(L10n.tr("llm.endpoint"))
                                .font(.system(size: 13))
                                .frame(width: 72, alignment: .leading)
                            TextField(TranslatorSettings.defaultEndpoint, text: $state.settings.translatorEndpoint)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        HStack(spacing: 6) {
                            Text(L10n.tr("llm.presets"))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            Button("Ollama") {
                                state.settings.translatorEndpoint = TranslatorSettings.defaultEndpoint
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button("OpenRouter") {
                                state.settings.translatorEndpoint = TranslatorSettings.openRouterEndpoint
                                if !state.settings.translatorModel.contains("/") {
                                    state.settings.translatorModel = TranslatorSettings.openRouterDefaultModel
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.leading, 82)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(L10n.tr("llm.model"))
                                .font(.system(size: 13))
                                .frame(width: 72, alignment: .leading)
                            TextField(TranslatorSettings.defaultModel, text: $state.settings.translatorModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        HStack(spacing: 6) {
                            Text(L10n.tr("llm.presets"))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            ForEach(modelPresets, id: \.self) { preset in
                                Button(preset) {
                                    state.settings.translatorModel = preset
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
                            Text(L10n.tr("llm.api_key"))
                                .font(.system(size: 13))
                                .frame(width: 72, alignment: .leading)
                            SecureField(L10n.tr("llm.api_key_placeholder"), text: $state.translatorAPIKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                        }
                        if TranslatorService.isInsecureRemoteEndpoint(
                            endpoint: state.settings.translatorEndpoint,
                            apiKey: state.translatorAPIKey
                        ) {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                                Text(L10n.tr("llm.insecure_http_warning"))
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

            SettingsSectionGroup(
                title: L10n.tr("llm.models.title"),
                footer: L10n.tr("llm.models.footer")
            ) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(RSPalette(colorScheme: colorScheme).muted)
                        TextField(L10n.tr("llm.models.search_placeholder"), text: $modelSearch)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                        if isLoadingModels {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        RSSecondaryButton(
                            title: L10n.tr("llm.models.refresh"),
                            isEnabled: !isLoadingModels,
                            compact: true
                        ) {
                            reloadToken += 1
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    Divider().padding(.leading, 14)

                    if let modelListError {
                        Text(modelListError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                    } else if availableModels.isEmpty && isLoadingModels {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L10n.tr("llm.models.loading"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    } else if filteredModels.isEmpty {
                        Text(L10n.tr("llm.models.empty"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(filteredModels.enumerated()), id: \.element.id) { index, model in
                                    let selected = state.settings.translatorModel == model.id
                                    Button {
                                        state.settings.translatorModel = model.id
                                    } label: {
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(model.id)
                                                    .font(.system(size: 12, design: .monospaced))
                                                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                                if let name = model.name, !name.isEmpty, name != model.id {
                                                    Text(name)
                                                        .font(.system(size: 10.5))
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer(minLength: 8)
                                            if selected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if index < filteredModels.count - 1 {
                                        Divider().padding(.leading, 14)
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 220)

                        Divider().padding(.leading, 14)

                        Text(L10n.tr("llm.models.count", filteredModels.count))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                }
            }
        }
        .task(id: "\(state.settings.translatorEndpoint)|\(state.translatorAPIKey)|\(reloadToken)") {
            let isManualReload = reloadToken != lastManualReloadToken
            if isManualReload {
                lastManualReloadToken = reloadToken
            }
            guard isManualReload || shouldAutoFetchModels else {
                fetchGeneration += 1
                isLoadingModels = false
                availableModels = []
                modelListError = nil
                return
            }
            if !isManualReload {
                // Debounce typing/pasting keys so we don't hammer the provider with requests.
                try? await Task.sleep(nanoseconds: 600_000_000)
            }
            guard !Task.isCancelled else { return }
            await fetchModels()
        }
        .onChange(of: state.translatorAPIKey) { _, newKey in
            let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.hasPrefix("sk-or-"), !isOpenRouter {
                state.settings.translatorEndpoint = TranslatorSettings.openRouterEndpoint
                if !state.settings.translatorModel.contains("/") {
                    state.settings.translatorModel = TranslatorSettings.openRouterDefaultModel
                }
            }
        }
    }

    private func fetchModels() async {
        fetchGeneration += 1
        let generation = fetchGeneration
        isLoadingModels = true
        modelListError = nil
        defer {
            if generation == fetchGeneration {
                isLoadingModels = false
            }
        }

        guard !Task.isCancelled, generation == fetchGeneration else { return }

        guard let url = modelsURL else {
            availableModels = []
            modelListError = L10n.tr("llm.models.error", "invalid endpoint")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        let key = state.translatorAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            guard let http = response as? HTTPURLResponse else {
                throw NSError(domain: "Ruspher", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid response"])
            }
            guard (200..<300).contains(http.statusCode) else {
                throw NSError(domain: "Ruspher", code: Int(http.statusCode), userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
            }
            let decoded = try JSONDecoder().decode(LLMModelListResponse.self, from: data)
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            availableModels = decoded.data
        } catch {
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            availableModels = []
            modelListError = L10n.tr("llm.models.error", error.localizedDescription)
        }
    }
}
