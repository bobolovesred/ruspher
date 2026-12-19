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
    static let defaultModel = "translategemma:4b"
    static let modelPresets = [
        "translategemma:4b",
        "translategemma:12b",
        "gemma4:e4b",
        "Hy-MT2-1.8B"
    ]
}

enum AppleTranslationPackStatus: Equatable {
    case installed
    case needsDownload
    case unsupported
    case unavailableOS
}

enum TranslatorError: LocalizedError {
    case sameLanguage
    case unavailableOS
    case packNotInstalled(String)
    case unsupportedPair(String)
    case invalidEndpoint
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
        case .httpStatus(let code, let detail):
            return detail.isEmpty ? L10n.tr("translator.error.http_status", code) : "HTTP \(code): \(detail)"
        case .emptyResponse:
            return L10n.tr("translator.error.empty")
        }
    }
}

enum TranslatorService {
    static let accentHex: UInt32 = 0xF5C542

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

    private static func translateWithOpenAICompatible(
        _ text: String,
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
            throw TranslatorError.failedModelMissing
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let prompt = """
        Translate the following text from \(settings.source.englishName) to \(settings.target.englishName). Output ONLY the translated text without explanations, notes, or surrounding quotes.

        \(text)
        """

        let payload = ChatRequest(
            model: modelName,
            messages: [
                .init(role: "user", content: prompt)
            ],
            temperature: 0.1,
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

private extension TranslatorError {
    static var failedModelMissing: TranslatorError {
        .httpStatus(0, L10n.tr("translator.error.missing_model"))
    }
}
