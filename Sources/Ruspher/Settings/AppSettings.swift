import Foundation

private struct LossyDecodable<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Every persisted user preference in one Codable value.
struct AppSettings: Codable, Equatable {
    var appLanguage: AppLanguage = .system
    var replacements: [Replacement] = Replacement.defaults
    var playSound: Bool = true
    var autoSpace: Bool = true
    var smartCase: Bool = true
    var voiceCommands: Bool = true
    var duckAudio: Bool = true
    var triggerKey: TriggerKey = .rightOption
    /// Empty string means system default input device.
    var inputDeviceUID: String = ""
    var translatorEnabled: Bool = true
    var translatorBackend: TranslationBackend = .apple
    var translatorSourceLang: TranslationLanguage = .ru
    var translatorTargetLang: TranslationLanguage = .en
    var translatorEndpoint: String = TranslatorSettings.defaultEndpoint
    var translatorModel: String = TranslatorSettings.defaultModel
    var polishLevel: PolishLevel = .off
    var polishStyle: PolishStyle = .auto
    var appProfiles: [AppProfile] = []

    private enum CodingKeys: String, CodingKey {
        case appLanguage
        case replacements
        case playSound
        case autoSpace
        case smartCase
        case voiceCommands
        case duckAudio
        case triggerKey
        case inputDeviceUID
        case translatorEnabled
        case translatorBackend
        case translatorSourceLang
        case translatorTargetLang
        case translatorEndpoint
        case translatorModel
        case polishLevel
        case polishStyle
        case appProfiles
    }

    init() {}

    /// Lenient decoding so older/newer settings payloads keep working.
    /// Every field falls back to its default independently; malformed elements
    /// inside the array fields are skipped without discarding the whole array.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        appLanguage = Self.decode(c, .appLanguage, default: d.appLanguage)
        replacements = Self.decodeLossyArray(c, .replacements, default: d.replacements)
        playSound = Self.decode(c, .playSound, default: d.playSound)
        autoSpace = Self.decode(c, .autoSpace, default: d.autoSpace)
        smartCase = Self.decode(c, .smartCase, default: d.smartCase)
        voiceCommands = Self.decode(c, .voiceCommands, default: d.voiceCommands)
        duckAudio = Self.decode(c, .duckAudio, default: d.duckAudio)
        triggerKey = Self.decode(c, .triggerKey, default: d.triggerKey)
        inputDeviceUID = Self.decode(c, .inputDeviceUID, default: d.inputDeviceUID)
        translatorEnabled = Self.decode(c, .translatorEnabled, default: d.translatorEnabled)
        translatorBackend = Self.decode(c, .translatorBackend, default: d.translatorBackend)
        translatorSourceLang = Self.decode(c, .translatorSourceLang, default: d.translatorSourceLang)
        translatorTargetLang = Self.decode(c, .translatorTargetLang, default: d.translatorTargetLang)
        translatorEndpoint = Self.decode(c, .translatorEndpoint, default: d.translatorEndpoint)
        translatorModel = Self.decode(c, .translatorModel, default: d.translatorModel)
        polishLevel = Self.decode(c, .polishLevel, default: d.polishLevel)
        polishStyle = Self.decode(c, .polishStyle, default: d.polishStyle)
        appProfiles = Self.decodeLossyArray(c, .appProfiles, default: d.appProfiles)
    }

    private static func decode<T: Decodable>(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys,
        default defaultValue: T
    ) -> T {
        do {
            return try container.decodeIfPresent(T.self, forKey: key) ?? defaultValue
        } catch {
            return defaultValue
        }
    }

    private static func decodeLossyArray<T: Decodable>(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys,
        default defaultValue: [T]
    ) -> [T] {
        guard container.contains(key) else { return defaultValue }
        guard let wrappers = try? container.decode([LossyDecodable<T>].self, forKey: key) else {
            return defaultValue
        }
        return wrappers.compactMap(\.value)
    }
}

extension AppSettings {
    /// Returns a copy with per-app formatting applied for the given bundle ID.
    func effectiveFormatting(for bundleID: String?) -> AppProfileFormatting {
        if let profile = AppProfile.matching(bundleID: bundleID, in: appProfiles) {
            return AppProfileFormatting(
                polishLevel: profile.polishLevel,
                polishStyle: profile.polishStyle,
                autoSpace: profile.autoSpace,
                smartCase: profile.smartCase,
                stripTrailingPeriod: profile.stripTrailingPeriod
            )
        }
        return AppProfileFormatting(
            polishLevel: polishLevel,
            polishStyle: polishStyle,
            autoSpace: autoSpace,
            smartCase: smartCase,
            stripTrailingPeriod: false
        )
    }
}

struct AppProfileFormatting: Equatable {
    let polishLevel: PolishLevel
    let polishStyle: PolishStyle
    let autoSpace: Bool
    let smartCase: Bool
    let stripTrailingPeriod: Bool
}
