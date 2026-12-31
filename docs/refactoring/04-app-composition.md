# Фаза 4. AppDelegate: композиция, меню, окна

## Проблема

`AppDelegate` (837 строк) совмещает:

- построение графа зависимостей (`state`, `history`, `recorder`, `engine`, `overlay`,
  `hotkey`, `models`, `dictation`, `quickHistory`, `scratchpad`);
- status item и два больших метода сборки/обновления меню
  (`rebuildStatusMenu` ~150 строк, `refreshMenu` ~66 строк);
- все `@objc`-действия меню (15 штук);
- настройку хоткеев и подписки Combine;
- окна настроек и онбординга (`showSettings`, `showOnboarding`, `finishOnboarding`);
- онбординг-флаги в `UserDefaults`, проверку Accessibility, preview-режимы.

## Целевая декомпозиция

### `Sources/Ruspher/App/AppComposition.swift`

- Создаёт и хранит все долгоживущие объекты и замыкания между ними.
- Содержит `DictationActions`-протокол (или прямой доступ к `dictation`) для меню,
  чтобы `StatusMenuController` не зависел от `DictationCoordinator` напрямую.
- `AppDelegate` держит один `composition`.

### `Sources/Ruspher/App/StatusMenuController.swift`

- `final class StatusMenuController: NSObject` — `NSStatusItem`, пункты меню,
  `rebuildStatusMenu()`, `refreshMenu()`, `updateStatusIcon(_:)`, `menuSymbol(_:)`.
- Все `@objc`-действия меню остаются в нём как цели (`item.target = self`), но
  делегируют в `DictationActions` / `ModelActions` / `WindowRouting` (протоколы или
  замыкания).
- Не знает про `AppState` напрямую? Достаточно передать `AppState` для чтения
  состояния модели/переводчика и `DictationStatusReading` для флагов
  `phase`, `hasLastText`, `hasLastAudio`, `hasPendingRecovery`.

### `Sources/Ruspher/App/WindowRouter.swift`

- `showSettings()`, `showOnboarding()`, `finishOnboarding()`, `checkPermissions()`,
  `promptAccessibility()`, `openAccessibilitySettings()`.
- Владеет `settingsWindow`, `onboardingWindow`, их настройкой (размеры, стиль).
- Зависимости: `AppState`, `HistoryStore`, `OverlayController`, `ModelCoordinator`
  (через замыкания/протокол), `LaunchAtLogin`, `TextInserter`.
- Флаг онбординга — через `SettingsStore`/константу, не сырой `UserDefaults.standard`.

### `Sources/Ruspher/App/HotkeyWiring.swift`

- Настройка `HotkeyMonitor`/`GlobalHotkey` и Combine-подписок на смену триггера,
  языка, переводчика.
- Принимает колбэки действий, не ссылается на `AppDelegate`.

### `Sources/Ruspher/App/PreviewRunner.swift`

- `handlePreviewIfNeeded()` + `runPreview(_:)`.
- Принимает `overlay`, `windowRouter`, `state`.

### `AppDelegate`

Остаётся только:

- `applicationDidFinishLaunching` — создать композицию, дернуть setup-методы;
- `application(_:open:)` — роутинг URL-схемы;
- `applicationWillTerminate`, `quit`, `applicationShouldTerminateAfterLastWindowClosed`,
  `applicationShouldHandleReopen`, `windowWillClose` (делегирует роутеру);
- `presentStartupWindow` + permission polling.

Цель: < 150 строк, без бизнес-логики и деталей UI.

## Тесты

- `URLSchemeRouter` (парсинг `ruspher://action` → enum) — если выносим разбор в
  чистый тип, покрыть тестами все действия и неизвестный action.
- `StatusMenuBuilder` можно проверить, если сборка пунктов станет чистой функцией
  от состояния (массив `MenuItemDescriptor`), а `StatusMenuController` только
  применяет его к `NSMenu`. Минимально — тест на `MenuState`/заголовки.

## Критерии готовности

- [x] `AppDelegate` < 200 строк; меню/окна/хоткеи/preview — в отдельных файлах.
- [x] `StatusMenuController` компилируется и обновляет меню без AppDelegate.
- [x] Все пункты меню и селекторы работают как раньше (smoke: `swift build`,
      `--preview settings`, `--preview onboarding`).
- [x] Порядок инициализации сохранён; retain-циклы разорваны `[weak self]`.
