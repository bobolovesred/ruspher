import Foundation
#if canImport(Translation)
import Translation
#endif

enum TranslationBackend: String, CaseIterable, Identifiable, Codable {
    case apple
    case ollama

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return L10n.tr("translator.backend.apple")
        case .ollama: return L10n.tr("translator.backend.ollama")
        }
    }

    var shortTitle: String {
        switch self {
        case .apple: return "Apple Translation"
        case .ollama: return "Ollama"
        }
    }
}

enum TranslationLanguage: String, CaseIterable, Identifiable, Codable {
    case ru, en, de, es, fr, zh, ja

    var id: String { rawValue }

    var code: String { rawValue.uppercased() }

    var title: String {
        switch self {
        case .ru: return "Русский"
        case .en: return "English"
        case .de: return "Deutsch"
        case .es: return "Español"
        case .fr: return "Français"
        case .zh: return "中文"
        case .ja: return "日本語"
        }
    }

    var englishName: String {
        switch self {
        case .ru: return "Russian"
        case .en: return "English"
        case .de: return "German"
        case .es: return "Spanish"
        case .fr: return "French"
        case .zh: return "Chinese"
        case .ja: return "Japanese"
        }
    }

    var localeLanguage: Locale.Language {
        Locale.Language(identifier: rawValue)
    }
}

struct TranslatorSettings: Equatable {
    var backend: TranslationBackend
    var source: TranslationLanguage
    var target: TranslationLanguage
    var endpoint: String
    var model: String
    var apiKey: String

    var pairLabel: String {
        "\(source.code) → \(target.code)"
    }

    static let defaultEndpoint = "http://localhost:11434/v1/chat/completions"
    static let openRouterEndpoint = "https://openrouter.ai/api/v1/chat/completions"
    static let defaultModel = "translategemma:4b"
    static let openRouterDefaultModel = "openrouter/auto"
    static let modelPresets = [
        "translategemma:4b",
        "translategemma:12b",
        "gemma4:e4b",
        "Hy-MT2-1.8B"
    ]
    static let openRouterModelPresets = [
        "openrouter/auto",
        "openai/gpt-4o-mini"
    ]
}

enum AppleTranslationPackStatus: Equatable {
    case installed
    case needsDownload
    case unsupported
    case unavailableOS
}

enum TranslatorError: LocalizedError, Equatable {
    case sameLanguage
    case unavailableOS
    case packNotInstalled(String)
    case unsupportedPair(String)
    case invalidEndpoint
    case missingModel
    case httpStatus(Int, String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .sameLanguage:
            return L10n.tr("translator.error.same_language")
        case .unavailableOS:
            return L10n.tr("translator.error.unavailable_os")
        case .packNotInstalled(let pair):
            return L10n.tr("translator.error.pack_not_installed", pair)
        case .unsupportedPair(let pair):
            return L10n.tr("translator.error.unsupported_pair", pair)
        case .invalidEndpoint:
            return L10n.tr("translator.error.invalid_endpoint")
        case .missingModel:
            return L10n.tr("translator.error.missing_model")
        case .httpStatus(let code, let detail):
            return detail.isEmpty ? L10n.tr("translator.error.http_status", code) : "HTTP \(code): \(detail)"
        case .emptyResponse:
            return L10n.tr("translator.error.empty")
        }
    }
}

enum TranslatorService {
    static let accentHex: UInt32 = 0xF5C542
    static let commandAccentHex: UInt32 = 0x22D3EE

    static func checkApplePackStatus(
        from source: TranslationLanguage,
        to target: TranslationLanguage
    ) async -> AppleTranslationPackStatus {
        guard source != target else { return .unsupported }
        #if canImport(Translation)
        if #available(macOS 26.0, *) {
            let availability = LanguageAvailability()
            let status = await availability.status(from: source.localeLanguage, to: target.localeLanguage)
            switch status {
            case .installed: return .installed
            case .supported: return .needsDownload
            case .unsupported: return .unsupported
            @unknown default: return .unsupported
            }
        }
        #endif
        return .unavailableOS
    }

    static func translate(_ text: String, settings: TranslatorSettings) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard settings.source != settings.target else { throw TranslatorError.sameLanguage }

        switch settings.backend {
        case .apple:
            return try await translateWithApple(trimmed, source: settings.source, target: settings.target)
        case .ollama:
            return try await translateWithOpenAICompatible(trimmed, settings: settings)
        }
    }

    // MARK: - Apple Translation (on-device, macOS 26+ headless)

    private static func translateWithApple(
        _ text: String,
        source: TranslationLanguage,
        target: TranslationLanguage
    ) async throws -> String {
        #if canImport(Translation)
        if #available(macOS 26.0, *) {
            let status = await checkApplePackStatus(from: source, to: target)
            let pair = "\(source.code) → \(target.code)"
            switch status {
            case .installed:
                let maxAttempts = 2
                var lastError: Error?
                for attempt in 1...maxAttempts {
                    do {
                        let session = TranslationSession(
                            installedSource: source.localeLanguage,
                            target: target.localeLanguage
                        )
                        let response = try await session.translate(text)
                        let output = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !output.isEmpty else { throw TranslatorError.emptyResponse }
                        return output
                    } catch let error as TranslatorError {
                        throw error
                    } catch {
                        lastError = error
                        if attempt < maxAttempts {
                            let ns = error as NSError
                            Log.write("apple translation transient error (\(ns.domain)#\(ns.code): \(ns.localizedDescription)); retrying")
                            try? await Task.sleep(nanoseconds: 250_000_000)
                        }
                    }
                }
                throw lastError ?? TranslatorError.emptyResponse
            case .needsDownload:
                throw TranslatorError.packNotInstalled(pair)
            case .unsupported, .unavailableOS:
                throw TranslatorError.unsupportedPair(pair)
            }
        }
        #endif
        throw TranslatorError.unavailableOS
    }

    // MARK: - Ollama / OpenAI-compatible (TranslateGemma, Gemma 4, Hy-MT2, etc.)

    private struct ChatRequest: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let messages: [Message]
        let temperature: Double
        let stream: Bool
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?
            }
            let message: Message
        }
        let choices: [Choice]
    }

    /// Polishes raw dictated speech using the configured OpenAI-compatible LLM
    /// (removing filler words, resolving mid-sentence self-corrections, and matching style).
    static func polishText(
        _ text: String,
        level: PolishLevel,
        style: PolishStyle,
        appName: String?,
        settings: TranslatorSettings
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, level != .off else { return trimmed }

        let levelInstruction: String
        switch level {
        case .off:
            return trimmed
        case .light:
            levelInstruction = """
            Remove only obvious filler words (e.g. "um", "uh", "like", "э-э", "эм", "ну типа", "короче"), \
            resolve clear self-corrections (e.g. "at 3, no 4" -> "at 4", "в три, ой, в четыре" -> "в четыре"), \
            and fix punctuation and capitalization. Keep the speaker's exact wording and phrasing otherwise.
            """
        case .clean:
            levelInstruction = """
            Remove filler words, resolve self-corrections, fix grammar, punctuation, and awkward phrasing \
            so the text reads smoothly and naturally without changing the speaker's meaning or facts. \
            Keep concise sentences; use bullet points only if the text clearly lists multiple items.
            """
        }

        let appContext = (appName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty || $0 == "—" ? nil : "Target app: \($0)."
        } ?? ""

        let systemPrompt = """
        You are a careful dictation post-processor. \(levelInstruction) \(style.promptHint) \(appContext)
        Output ONLY the cleaned text in the SAME language as the input. Do not add explanations, quotes, greetings, or answer any question in the text.
        """

        return try await completeChat(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            temperature: level == .light ? 0.1 : 0.25,
            settings: settings
        )
    }

    /// Executes a spoken editing command on `selectedText` (or answers/drafts when empty)
    /// using the configured OpenAI-compatible LLM endpoint (Ollama / LM Studio / remote).
    static func runCommand(
        instruction: String,
        selectedText: String?,
        settings: TranslatorSettings
    ) async throws -> String {
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInstruction.isEmpty else { throw TranslatorError.emptyResponse }

        let target = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSelection = (target?.isEmpty == false)

        let systemPrompt: String
        let userPrompt: String
        if hasSelection, let target {
            systemPrompt = """
            You are a precise inline text editor. Apply the user's instruction to the provided text. \
            Output ONLY the edited text — no explanations, no commentary, no surrounding quotes or markdown fences unless requested. \
            Preserve the original language unless the instruction explicitly asks to translate.
            """
            userPrompt = """
            Instruction: \(trimmedInstruction)

            Text:
            \(target)
            """
        } else {
            systemPrompt = """
            You are a concise inline writing assistant. Fulfill the user's spoken request directly. \
            Output ONLY the resulting text or answer — no preamble, no filler, no meta-commentary. \
            Respond in the same language as the request unless asked otherwise.
            """
            userPrompt = trimmedInstruction
        }

        return try await completeChat(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            temperature: hasSelection ? 0.2 : 0.4,
            settings: settings
        )
    }

    private static func translateWithOpenAICompatible(
        _ text: String,
        settings: TranslatorSettings
    ) async throws -> String {
        let prompt = """
        Translate the following text from \(settings.source.englishName) to \(settings.target.englishName). Output ONLY the translated text without explanations, notes, or surrounding quotes.

        \(text)
        """
        return try await completeChat(
            systemPrompt: nil,
            userPrompt: prompt,
            temperature: 0.1,
            settings: settings
        )
    }

    private static func completeChat(
        systemPrompt: String?,
        userPrompt: String,
        temperature: Double,
        settings: TranslatorSettings
    ) async throws -> String {
        let rawURL = settings.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw TranslatorError.invalidEndpoint
        }

        let modelName = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty else {
            throw TranslatorError.missingModel
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        var messages: [ChatRequest.Message] = []
        if let systemPrompt, !systemPrompt.isEmpty {
            messages.append(.init(role: "system", content: systemPrompt))
        }
        messages.append(.init(role: "user", content: userPrompt))

        let payload = ChatRequest(
            model: modelName,
            messages: messages,
            temperature: temperature,
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslatorError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data.prefix(240), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw TranslatorError.httpStatus(http.statusCode, body)
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let rawContent = decoded.choices.first?.message.content else {
            throw TranslatorError.emptyResponse
        }
        let cleaned = stripReasoningAndWhitespace(rawContent)
        guard !cleaned.isEmpty else { throw TranslatorError.emptyResponse }
        return cleaned
    }

    static func isInsecureRemoteEndpoint(endpoint: String, apiKey: String) -> Bool {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return false }
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased() else {
            return false
        }
        return host != "localhost" && host != "127.0.0.1" && host != "::1" && !host.hasSuffix(".local")
    }

    private static let closedThinkRegex = try? NSRegularExpression(
        pattern: "<think>[\\s\\S]*?</think>",
        options: [.caseInsensitive]
    )
    private static let unclosedThinkRegex = try? NSRegularExpression(
        pattern: "<think>[\\s\\S]*$",
        options: [.caseInsensitive]
    )

    static func stripReasoningAndWhitespace(_ text: String) -> String {
        var result = text
        if let regex = closedThinkRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        if let unclosed = unclosedThinkRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = unclosed.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }
}
