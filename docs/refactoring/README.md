# Рефакторинг Ruspher

План и журнал рефакторинга кодовой базы. Цель — убрать god-object'ы, развести
ответственности, добавить швы для тестов и снизить стоимость каждой новой фичи,
**не меняя поведение приложения**.

## Принципы

1. **Поведение не меняется.** Любой шаг — сначала характер-тесты, потом перенос кода.
2. **Маленькие проверяемые шаги.** После каждого шага: `swift build && swift test` зелёные.
3. **Сначала данные и чистая логика, потом оркестрация и UI.**
4. **Не трогаем то, что не мешает.** Metal-рендерер (`Sources/Ruspher/Metal/`) и
   низкоуровневые обвязки AppKit/Carbon остаются как есть — у них низкий churn и
   высокая предметная сложность.
5. **Фасады сохраняют старый API там, где это дёшево.** Это позволяет мигрировать
   вызовы постепенно и не ломать тесты одним коммитом.

## Карта проблем (исходное состояние)

| Файл | Строк | Проблема |
| --- | ---: | --- |
| `DictationCoordinator.swift` | 1085 | Оркестрирует всё: запись, ASR, LLM, файлы, recovery, оверлей, таймеры; состояние — россыпь флагов; 3 копии async-пайплайна |
| `TextInserter.swift` | 1001 | Статический enum со всем сразу: кэш стратегий в `UserDefaults`, AX-стратегии, clipboard, эвристики |
| `AppDelegate.swift` | 837 | Composition root + билдер меню + хоткеи + окна + онбординг + preview + 15 `@objc` действий |
| `AppState.swift` | 554 | Настройки (19 ключей `UserDefaults` вручную), UI-состояние, рантайм-статус и текстовая логика в одном `ObservableObject` |
| `ModelManager.swift` | 714 | Смешаны каталог моделей, загрузка, проверка файлов, download delegate |
| `StatsView.swift`, `OverlayPanel.swift`, `DesignSystem.swift` | ~1600 | UI-файлы с бизнес-логикой (агрегация статистики, анимация) |

Системные симптомы:

- 18 прямых обращений к `UserDefaults.standard` вне `AppState`, 0 `@AppStorage`.
- 35 функций длиннее 50 строк, 10 — длиннее 100.
- 4 синглтона (`ModelManager.shared`, `FileSecretStore.shared`, `KeychainStore.shared`),
  глобальный `L10n` с локом.
- 39 тестов на 14k строк; оркестрация и UI непокрыты, потому что зашиты в AppKit/глобалы.

## Фазы

| Фаза | Документ | Результат | Статус |
| --- | --- | --- | --- |
| 1. Настройки и состояние | [01-settings-and-state.md](01-settings-and-state.md) | `AppSettings` + `SettingsStore`, миграция, тонкий `AppState` | ✅ |
| 2. Текстовая логика | [02-text-processing.md](02-text-processing.md) | `TextProcessor` / `ReplacementEngine` вынесены из `AppState` | ✅ |
| 3. Диктовка | [03-dictation-coordinator.md](03-dictation-coordinator.md) | `TextTransformRunner`, `AudioClipRetention`, `RecordingSession`, разбиение координатора | ✅ |
| 4. Композиция и меню | [04-app-composition.md](04-app-composition.md) | `AppComposition`, `StatusMenuController`, `WindowRouter`, `PermissionsCoordinator`, `HotkeyWiring` | ✅ |
| 5. Вставка текста | [05-text-inserter.md](05-text-inserter.md) | `InsertionStrategyCache` с тестами, разбиение `TextInserter` | ✅ |
| 6. Тесты | [06-testing.md](06-testing.md) | Покрытие новой логики и швов | ✅ |
| 7. Бэклог найденных багов | [07-followups.md](07-followups.md) | Список гонок/утечек для отдельных исправлений | 📋 |
| 8. Багухант (10 агентов) | [BUG_HUNT.md](BUG_HUNT.md) | Сводный отчёт: 4 high, ~36 medium, low-список | ✅ |
| 9. Фиксы (10 агентов) | [FIXES.md](FIXES.md) | Все high/medium и большинство low исправлены, тесты 77 → 216; остатки в FIXES.md | ✅ |

Статусы: ⬜ не начато · 🟡 в работе · ✅ готово.

## Целевая структура

```text
Sources/Ruspher/
  AppDelegate.swift              # только жизненный цикл NSApplication (26 строк)
  App/
    AppComposition.swift         # сборка графа зависимостей, lifecycle, startup
    AppCommandRouter.swift       # @objc-действия меню + роутинг URL-схемы
    AppURLRouter.swift           # чистый парсер ruspher://
    StatusMenuController.swift   # status item, меню, динамическое обновление
    WindowRouter.swift           # окна настроек и онбординга, NSWindowDelegate
    PermissionsCoordinator.swift # микрофон + Accessibility, polling
    HotkeyWiring.swift           # HotkeyMonitor / GlobalHotkey / подписки
    DesignPreviewRunner.swift    # --preview
    OnboardingPreferences.swift  # didCompleteOnboarding / didShowFirstRunHint
  Settings/
    AppSettings.swift            # Codable-модель всех настроек
    SettingsStore.swift          # слот appSettings.v2 + миграция legacy-ключей
                                 # + SecretStoreMigrator
  Text/
    ReplacementEngine.swift      # Replacement, замены, команды, сниппеты
    TextProcessor.swift          # (внутри ReplacementEngine.swift) кэш правил
  Dictation/
    DictationCoordinator.swift   # оркестрация фаз (549 строк)
    DictationCoordinator+Actions.swift    # recover/translate-last/retranscribe/file
    DictationCoordinator+Transform.swift  # translate/command/polish через runner
    DictationTypes.swift         # CancellationFlag, LastAudioCapture, RecordingSession
    TextTransformRunner.swift    # единый async-пайплайн + генерации/отмена
    AudioClipRetention.swift     # кэш аудио + TTL + memory pressure
  TextInserter.swift             # публичный API и форматирование (остался на месте)
  Insertion/
    TextInserter+Accessibility.swift
    TextInserter+Clipboard.swift
    InsertionStrategyCache.swift # кэш стратегий с TTL/LRU/троттлингом
  ...
```

Часть имён может отличаться от итоговой реализации — ориентир в том, чтобы каждый
тип имел одну причину для изменения.

## Проверка

```bash
swift build
swift test
./build_app.sh            # smoke-сборка .app
```

Было: 39 тестов. Стало: **91 тест**, все зелёные (`swift test`, ~1.5 c).

## Результаты

| Метрика | До | После |
| --- | ---: | ---: |
| `AppDelegate.swift` | 837 строк | 26 строк |
| `AppState.swift` | 554 строки | 213 строк |
| `DictationCoordinator.swift` | 1085 строк | 549 (+307 Actions, +164 Transform) |
| `TextInserter.swift` | 1001 строка | 241 (+421 AX, +292 Clipboard, +92 Cache) |
| Прямые `UserDefaults.standard` вне `SettingsStore`/`TextInserter` | 18 | 3 (`L10n` init, `UpdateChecker`) |
| Тесты | 39 | 91 |

Ключевые изменения:

- Персистентные настройки — один Codable-слот `appSettings.v2` с миграцией
  legacy-ключей (покрыто тестами); API-ключ остался в secret store.
- Текстовая логика вынесена в чистый `ReplacementEngine` + `TextProcessor`.
- В `DictationCoordinator` три копии async-пайплайна заменены на `TextTransformRunner`,
  кэш аудио — на `AudioClipRetention`, флаги записи собраны в `RecordingSession`,
  действия и LLM-трансформации разнесены в extension'ы.
- `AppDelegate` разобран на `AppComposition`, `StatusMenuController`,
  `WindowRouter`, `PermissionsCoordinator`, `HotkeyWiring`, `DesignPreviewRunner`,
  `AppURLRouter`, `OnboardingPreferences`.
- `TextInserter` разбит по ответственностям, кэш стратегий — `InsertionStrategyCache`
  с инжектируемыми часами/`UserDefaults` и тестами на TTL/LRU/троттлинг.
- Поведение приложения сохранено 1:1; найденные по пути гонки и утечки не чинились
  молча, а собраны в [07-followups.md](07-followups.md).

## Риски и митигации

- **Потеря пользовательских настроек при миграции** — миграция из legacy-ключей
  покрыта тестами; старые ключи удаляются только после успешной записи нового слота.
- **Изменение поведения диктовки** — токены операций и порядок вызовов оверлея
  сохраняются 1:1; тесты на `TextTransformRunner` проверяют отмену и устаревшие колбэки.
- **Поломка `@objc` селекторов меню** — все действия меню остаются `@objc`-методами
  `AppCommandRouter` (`NSObject`-таргет пунктов меню); `StatusMenuController` только
  строит меню, `AppDelegate` делегирует ему жизненный цикл и URL-схему.
- **Порядок инициализации** — `AppComposition` создаётся как свойство `AppDelegate`
  при его инициализации в `main.swift`, а `composition.start()` вызывается в
  `applicationDidFinishLaunching`; композиция хранит те же lazy-зависимости, что и
  раньше, а циклы замыканий разрываются через `[weak self]`.
