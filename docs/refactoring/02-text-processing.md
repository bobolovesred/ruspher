# Фаза 2. Текстовая логика

## Проблема

В `AppState` (~300 строк из 554) живёт чистая текстовая логика:

- компиляция и применение замен (`compileReplacements`, `applyCompiledReplacements`);
- голосовые команды «новая строка» / «новый абзац» (`compiledVoiceCommands`);
- сниппеты `{date}`, `{iso_date}`, `{time}`, `{datetime}`, `{clipboard}`;
- `protectedCapitalizedTerms`, `mergeReplacements`;
- подбор форматирования по `AppProfile` (`effectiveFormatting`).

Из-за этого текстовая логика перемешана с `@Published`-состоянием и `UserDefaults`,
а `AppState` знает про `NSRegularExpression` и `NSPasteboard`.

## Целевая модель

### `Sources/Ruspher/Text/ReplacementEngine.swift`

Чистый enum без состояния и зависимостей от AppKit (кроме дефолтного провайдера
буфера обмена, который инжектится):

- `struct CompileRule` (внутренний) + `compile(_ rules:)`;
- `apply(rules:to:voiceCommands:now:clipboardProvider:)`;
- `applyCompiled(_:to:voiceCommands:now:clipboardProvider:)`;
- `expandSnippetPlaceholders(_:now:locale:clipboardProvider:)`;
- `SnippetTokens` / `containsSnippetToken`.

### `Sources/Ruspher/Text/TextProcessor.swift`

`struct TextProcessor` — состояние для частого пути диктовки:

- `init(rules: [Replacement], voiceCommands: Bool)` — компилирует правила один раз;
- `func apply(to text: String, now: Date, clipboardProvider:) -> String`;
- `func with(replacements:voiceCommands:) -> TextProcessor` (дешёвая рекомпиляция);
- `protectedCapitalizedTerms` — вычисляемое свойство от правил.

`AppState` хранит `private var processor: TextProcessor`, обновляемый при изменении
`settings.replacements` / `settings.voiceCommands`. Публичные методы-фасады:

- `applyReplacements(to:now:clipboardProvider:)` → `processor.apply(...)`;
- `protectedCapitalizedTerms` → `processor.protectedCapitalizedTerms`;
- `mergeReplacements(_:)` — на уровне настроек (работает с массивом, возвращает
  количество добавленных);
- `static applyReplacements(...)` — делегирует в `ReplacementEngine` (сохраняет
  существующие тесты и внешних вызывающих).

### `Sources/Ruspher/Text/AppProfile.swift`

- `AppProfile.matching(bundleID:in:)` остаётся;
- `effectiveFormatting(for:in:fallback:)` — чистая функция (или метод `AppProfile`),
  `AppState.effectiveFormatting` становится тонкой обёрткой над `settings`.

## Тесты

- Все существующие тесты замен/команд/сниппетов остаются зелёными.
- Новые:
  - `testTextProcessorCachesRulesAndSeesSettingsChange` — создали процессор,
    применили, поменяли правила → новый `apply` использует новые правила;
  - `testReplacementEngineAppliesRulesInOrder` — порядок правил и границы слов;
  - `testProtectedCapitalizedTerms` — только заглавные непустые термины;
  - `testMergeReplacementsTrimsAndSkipsExisting`.

## Критерии готовности

- [x] `AppState` не содержит `NSRegularExpression` и логики сниппетов.
- [x] `ReplacementEngine` можно тестировать без `AppState` и `UserDefaults`.
- [x] Поведение `AppState.applyReplacements` идентично прежнему (тесты).
