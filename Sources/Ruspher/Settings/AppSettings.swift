import Foundation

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

    init() {}

    /// Lenient decoding so older/newer settings payloads keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? d.appLanguage
        replacements = try c.decodeIfPresent([Replacement].self, forKey: .replacements) ?? d.replacements
        playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? d.playSound
        autoSpace = try c.decodeIfPresent(Bool.self, forKey: .autoSpace) ?? d.autoSpace
        smartCase = try c.decodeIfPresent(Bool.self, forKey: .smartCase) ?? d.smartCase
        voiceCommands = try c.decodeIfPresent(Bool.self, forKey: .voiceCommands) ?? d.voiceCommands
        duckAudio = try c.decodeIfPresent(Bool.self, forKey: .duckAudio) ?? d.duckAudio
        triggerKey = try c.decodeIfPresent(TriggerKey.self, forKey: .triggerKey) ?? d.triggerKey
        inputDeviceUID = try c.decodeIfPresent(String.self, forKey: .inputDeviceUID) ?? d.inputDeviceUID
        translatorEnabled = try c.decodeIfPresent(Bool.self, forKey: .translatorEnabled) ?? d.translatorEnabled
        translatorBackend = try c.decodeIfPresent(TranslationBackend.self, forKey: .translatorBackend) ?? d.translatorBackend
        translatorSourceLang = try c.decodeIfPresent(TranslationLanguage.self, forKey: .translatorSourceLang) ?? d.translatorSourceLang
        translatorTargetLang = try c.decodeIfPresent(TranslationLanguage.self, forKey: .translatorTargetLang) ?? d.translatorTargetLang
        translatorEndpoint = try c.decodeIfPresent(String.self, forKey: .translatorEndpoint) ?? d.translatorEndpoint
        translatorModel = try c.decodeIfPresent(String.self, forKey: .translatorModel) ?? d.translatorModel
        polishLevel = try c.decodeIfPresent(PolishLevel.self, forKey: .polishLevel) ?? d.polishLevel
        polishStyle = try c.decodeIfPresent(PolishStyle.self, forKey: .polishStyle) ?? d.polishStyle
        appProfiles = try c.decodeIfPresent([AppProfile].self, forKey: .appProfiles) ?? d.appProfiles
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
