# Исправления по итогам багуханта (10 агентов)

Каждый агент работал в отдельном git worktree над своей зоной ответственности,
исправлял все пункты `BUG_HUNT.md` и `07-followups.md`, добавлял регрессионные
тесты и коммитил. Ветки смержены в `main` без конфликтов; финальная интеграция
(потоковая транскрипция файлов, перевод координатора на `insertAsyncWithResult`,
`HotkeyMonitor.didStartRecording`) выполнена после мержа.

## Что исправлено по зонам

1. **Настройки/секреты/CLI** (`fix1-settings`)
   - `AppSettings`: толерантный пофилдовый декод, lossy-массивы `replacements`/`appProfiles`.
   - `SettingsStore`: бэкап битого v2-слота (`appSettings.v2.corrupt.<ts>`) и битых legacy-данных; `save() -> Bool`, legacy-ключи удаляются только после успешной записи.
   - `SecretStoreMigrator`: инжектируемый Keychain, удаление записи после миграции + флаг `translatorAPIKey.keychainMigrated`, корректная очистка без «воскрешения».
   - `Replacement`: кастомный `init(from:)` с `decodeIfPresent(id)`; фильтр правил из одних пробелов.
   - `L10n.configure(language:)`/`configure(from:)`; CLI-режимы читают язык из `appSettings.v2`.
   - `CLIArguments`: валидация обязательных аргументов и preview-режимов (usage + exit 2).
   - `AppState.mergeReplacements`: одна мутация настроек вместо N.
2. **Модели** (`fix2-models`)
   - Санитизация имён и проверка пути внутри `modelsDirectory` (path traversal через `%2F`), инъекция директории для тестов.
   - `URLSession`-колбэки привязаны к task/modelID, generation-защита в `ModelCoordinator`.
   - Rollback модели при ошибке загрузки синхронизирует `activeModelID/modelReady/loadedArch`.
   - `importLocalModel` не перезаписывает встроенные/существующие файлы, генерирует уникальные имена.
   - Согласован порог размера локально импортированных моделей (`isPresent`).
   - HTTPS-редиректы, переиспользование завершённых файлов bundle, очистка `.part`.
   - Запрет удаления активной модели во время диктовки; сериализация записи `customModels/activeModelID`.
   - SHA-256 для 3 встроенных моделей не добавлены (нужны достоверные константы от источников).
3. **Аудио** (`fix3-audio`)
   - `AudioFile.loadStreaming` — чанковая загрузка без накопления всего PCM; `load` построен на ней; мелкие копии/резервы минимизированы.
   - `AudioClipRetention`: lock, generation-токен таймера, memory pressure на `workQueue`.
   - `AudioDucker`: deadlock-safe `restoreSync`, реакция на смену выходного устройства.
   - Краевые случаи ресемплера/`splitIntoChunks`.
4. **Диктовка** (`fix4-dictation`)
   - Токены/контексты операций для всех колбэков (`finishInsertion`, recorder, retranscribe, insertion), отмена ASR через `CancellationFlag`.
   - Recovery ownership, `hitRecordingLimit` в контексте операции, повторная проверка фазы после `NSOpenPanel`, инвалидация ожидания модели.
   - `insertTextOrCopy`/`copyLastTranscript` не трогают overlay вне `.idle`, используют профиль приложения.
   - `OverlayModel.messageID` + отмена предыдущего таймера.
   - `TextTransformRunner`: lock-изоляция, `deinit`-отмена, проверка отмены до старта, 0 предупреждений Swift 6.
   - `AudioRecorder`: ресемплер по токену сессии, хвостовые tap-буферы, асинхронный `stop()` без активной записи.
   - `TranscriptionEngine`: единые лимиты модели/сессии для live/файлов, `deinit` освобождает C-ресурсы, отмена.
   - `CrashRecoveryStore`: очередь, staging-запись пары pcm/meta с откатом, проверка `sampleCount`, async `loadPending`.
5. **Хоткеи и вставка** (`fix5-hotkeys`)
   - `HotkeyMonitor`: корректное завершение записи при смене ключа/stop/start, `maxQuickTapDuration = 0.25`, `didStartRecording`, очистка таймстампов в `resetLock`, deinit, идемпотентный `start()`.
   - `GlobalHotkey`: retained-контекст со слабой ссылкой, deinit `unregister()`, lock.
   - `InsertionStrategyCache`: кламп `maxEntries`, future-даты трактуются как истёкшие.
   - `TextInserter`: нет двойной вставки без `AXValue`, общий snapshot для перекрывающихся clipboard-паст, ревалидация frontmost PID и PID в `focusedElement`, ранний AX-таймаут, увеличенное окно верификации, `lastInsertChar` без хвостовых пробелов, независимый smartCase в fallback, эмодзи/кавычки в smartCase/autoSpace, `InsertResult`/`insertAsyncWithResult`, корректный sync-путь.
6. **Переводчик/обновления/автозапуск** (`fix6-translator`)
   - Apple Translation: отмена прерывает ретрай, таймауты (`availability`, `translate`).
   - Запрет отправки API-ключа на удалённый `http://`, валидация `/models`, безопасные сообщения об ошибках без тела ответа.
   - Безопасный `stripReasoningAndWhitespace`, разделители/защита от prompt injection, ретраи OpenAI-пути.
   - `UpdateChecker`: не кэшировать ошибки, кэш-хит вызывает completion (сохранённый результат), корректное сравнение prerelease-версий.
   - `LaunchAtLogin`: обработка `.requiresApproval` как неуспеха регистрации.
   - `AppProfile`: толерантный `Codable`, `applyTrailingPeriodRule` не ломает `"."`/пробелы/`\r`.
7. **UI настроек** (`fix7-ui-settings`)
   - Apple-pack: свежая конфигурация/пересоздание по паре, generation-токены для pack/test, корректный сброс при смене настроек.
   - `LLMSettingsView`: `isLoadingModels` через `defer` + токен, loading-плейсхолдер, меньше шума `/models`, ключи `llm.endpoint`/`llm.api_key`/`llm.models.loading`.
   - `GeneralSettingsView`: Download/Reload с учётом `modelLoading`, launch-ошибка отдельно, очистка `lastError`.
   - `ModelsSettingsView`: ошибка Custom model рядом с формой, accessibilityLabel иконкам.
   - `AboutSettingsView`: очистка `availableUpdate` при `.failed`.
8. **UI данных/дизайн** (`fix8-ui-data`)
   - `DictationStats.weekPeakWords` для недельной карточки; кэш `stats` в `StatsDashboardView`; локальный hover.
   - `HistoryFilter` (text/appName/originalText/translationPair, trim), подтверждение Clear all, сброс query, локальные даты через `RelativeDateTimeFormatter` + `L10n.locale`.
   - Словарь: экспорт только валидных правил, сброс статуса, accessibilityLabel.
   - `palette.muted` повышен до WCAG AA (light `#686C77`, dark `#878B95`), убран снижающий контраст opacity.
9. **App-композиция** (`fix9-app-wiring`)
   - `AppCommandRouter`: guard `phase == .idle` для Scratchpad; тестируемая `AppURLRouter.dispatch`.
   - `AppComposition`: `defaults` (и инъекции для тестов) доходят до `AppState`/preferences.
   - `WindowRouter`: единый путь закрытия онбординга, колбэк ровно один раз, удалён мёртвый API.
   - `PermissionsCoordinator.deinit`, удалён мёртвый `HotkeyWiring.restartListening`.
   - `DesignPreviewMode`/`Selection`: `--preview` валиден только с известным режимом.
   - `StatusMenuSnapshot` + подписки меню на состояние модели/обновлений, тесты.
10. **История/панели** (`fix10-history-panels`)
    - Бэкапы битых `history.json`/`stats.json` + логирование ошибок записи.
    - Применение `limit` при загрузке; `HistoryAggregates.remove` при delete; рекорд длительности отдельно от слов.
    - `QuickHistory`: сохранение `previousApp` при открытии из окна Ruspher, IME-safe Return, hover не скроллит, отдельные Button для строки/копирования, `deinit` снимает keyMonitor.
    - `Scratchpad`: `@FocusState`, возврат фокуса, логирование ошибок файла.

## Пост-мерж интеграция

- `DictationCoordinator.transcribeAudioFile` переведён на `AudioFile.loadStreaming` + временный raw-Float32 файл + `TranscriptionEngine.transcribeLongAudioFile` (оконная обработка без загрузки всего файла в RAM; TinyASR тоже читает файл блоками).
- `DictationCoordinator.finishInsertion` и `insertTextOrCopy` используют `TextInserter.insertAsyncWithResult` (`preparedText`, `copiedToClipboard`).
- `HotkeyWiring` подключает `hotkey.didStartRecording`.
- `L10n` в CLI, docs и финальные тесты сведены вручную.

## Финальная проверка

- `swift build` — успешно, **0 предупреждений**.
- `swift test` — **216 тестов, 0 падений** (было 77).
- `./build_app.sh --install` — релизная сборка установлена в `/Applications/Ruspher.app`.

## Что осталось честно отметить

Не сделано намеренно/не входило в батч:
- **Debounce записи настроек и API-ключа** (followup #18): `AppSettings` и `translatorAPIKey` по-прежнему пишутся синхронно на каждое изменение поля/символ — данные не теряются, но при вводе длинного ключа/словаря есть микро-фризы.
- **Распил `AppState`** на runtime/UI/настройки (followup #20) и `AppState.hoveredStatsDayID`: `StatsView` больше поле не использует (локальный hover), но само поле оставлено для совместимости.
- **Разбиение `insertViaAccessibility`** на мелкие методы (followup #17) — файл разделён по ответственностям, но функция осталась цельной.
- **`PasteboardSnapshot`** не сохраняет lazy/promised типы буфера (задокументировано в коде; обычные типы восстанавливаются).

Требует внешних данных/живого прогона:
- SHA-256 для `parakeet-tdt-v3`, `whisper-small`, `qwen3-asr-0.6b` не добавлены: нужны достоверные хеши от источников моделей (сейчас есть размер, GGUF-магия, HTTPS-редиректы).
- `AudioFile.loadStreaming`/`transcribeLongAudioFile` не имеют интеграционного теста со звуком через реальную модель (нет модели в CI); покрыты чистые части (ресемплинг, chunking, лимиты, отмена, чтение PCM-хелперов).
- ID/edge-кейсы, зависящие от конкретных приложений (AX/clipboard-поведение Telegram/Electron/терминалов), проверены логически и unit-тестами чистых частей, но не e2e-автоматизацией без GUI.
