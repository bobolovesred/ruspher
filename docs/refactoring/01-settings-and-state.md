# Фаза 1. Настройки и AppState

## Проблема

`AppState` одновременно хранит:

- 19 персистентных настроек (`UserDefaults`-ключи, ручной `init` на ~100 строк,
  `didSet` на каждое поле);
- API-ключ переводчика с миграцией `UserDefaults → FileSecretStore`;
- рантайм-статус моделей (`models`, `modelReady`, `downloadProgress`, …);
- UI-состояние (`settingsSection`, `settingsQuery`, `copiedHistoryID`, …);
- чистое преобразование текста (замены, голосовые команды, сниппеты) — см. фазу 2.

Из-за этого любая новая настройка — это правка `Keys`, `@Published`, `didSet`, `init`,
вьюхи и иногда миграций. Тесты проверяют настройки через `UserDefaults`-хаки.

## Целевая модель

### `Sources/Ruspher/Settings/AppSettings.swift`

```swift
struct AppSettings: Codable, Equatable {
    var appLanguage: AppLanguage = .system
    var replacements: [Replacement] = Replacement.defaults
    var playSound: Bool = true
    var autoSpace: Bool = true
    var smartCase: Bool = true
    var voiceCommands: Bool = true
    var duckAudio: Bool = true
    var triggerKey: TriggerKey = .rightOption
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
}
```

- `Codable` с `decodeIfPresent` для обратной/прямой совместимости.
- Дефолты замен `[гитхаб → GitHub, кубернетес → Kubernetes]` — в одном месте
  (`Replacement.defaults`), а не в `init` `AppState`.

### `Sources/Ruspher/Settings/SettingsStore.swift`

- `load(from defaults: UserDefaults)`:
  1. если есть слот `appSettings.v2` — декодирует его;
  2. иначе собирает `AppSettings` из legacy-ключей (те же имена, что были в
     `AppState.Keys`), с текущими дефолтами;
  3. сохраняет полученное в `appSettings.v2`, затем удаляет только известные
     legacy-ключи настроек.
- `save(_ settings: AppSettings)` — JSON в один слот.
- Ключ API переводчика остаётся вне `AppSettings` (секрет): выносится в
  `SecretStoreMigrator`, который также инкапсулирует fallback «если secret store
  не смог записать — пишем в UserDefaults» и миграцию из `KeychainStore`.
- Хранилище инжектится (`UserDefaults`, `SecretStoring`) — тесты на отдельном suite.

### `AppState`

Остаётся `ObservableObject`, но настройки держит одним `@Published`:

```swift
@Published var settings: AppSettings {
    didSet { settingsStore.save(settings) }
}
```

- Служебные реакции (`L10n.overrideLanguage`, пересчёт статуса) — через явные
  методы/подписки в `AppState`, а не внутри каждого `didSet`.
- Рантайм-статус и UI-состояние остаются в `AppState` (они не персистентятся),
  но группируются по `MARK`-секциям.
- `translatorSettings` — производное от `settings` + `translatorAPIKey`.

## Миграция вызовов

Вьюхи и логика переходят с `state.playSound` на `state.settings.playSound`,
а биндинги — с `$state.autoSpace` на `$state.settings.autoSpace`
(`$state.settings` даёт `Binding<AppSettings>` через `@ObservedObject`).

Затронутые файлы: `GeneralSettingsView`, `DictionarySettingsView`,
`TranslatorSettingsView`, `LLMSettingsView`, `HistorySettingsView`,
`ModelsSettingsView`, `DictationCoordinator`, `ModelCoordinator`, `AppDelegate`,
`OnboardingView`, `SettingsView` (где используются настройки).

## Тесты

- `testSettingsStoreMigratesLegacyKeys` — все legacy-ключи подхватываются, включая
  замены/профили (JSON-data), новые ключи отсутствуют → дефолты.
- `testSettingsStoreRoundTrip` — сохранение и загрузка всех полей.
- `testSettingsStoreRemovesLegacyKeysAfterMigration`.
- `testSettingsStoreKeepsV2SlotOnSubsequentLoad`.
- `testAppStateSettingsPersistToSingleSlot` — `state.settings.playSound = false`
  пишется в слот и читается новым экземпляром.
- Существующие тесты API-ключа продолжают проходить без изменений.

## Критерии готовности

- [x] `AppState` не содержит `UserDefaults`-ключей и ручного парсинга настроек.
- [x] Новая настройка добавляется в одном `AppSettings` + место использования.
- [x] Старые пользовательские данные мигрируют без потерь (тесты).
- [x] `swift build && swift test` зелёные.
