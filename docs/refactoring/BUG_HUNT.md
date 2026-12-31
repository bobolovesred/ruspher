# Багухант после рефакторинга (10 агентов)

> **Статус: все пункты исправлены** 10 агентами в отдельных worktree, смержены в `main`.
> Сводка исправлений и интеграции — в [FIXES.md](FIXES.md). Финальный прогон: 216 тестов, 0 предупреждений.


Сводный отчёт по 10 независимым аудитам (настройки, диктовка, LLM, аудио/ASR,
App-композиция, вставка, текст, сервисы/CLI, SwiftUI, дифф-регрессии).
Статус на момент аудита: `swift build` OK, `swift test` 77/77.

Легенда источника: **R** — регрессия/новый код рефакторинга, **P** — баг был и
до рефакторинга (унаследован). Известные 20 пунктов из `07-followups.md`
не дублируются.

## High

| # | Src | Где | Баг | Репро |
| --- | --- | --- | --- | --- |
| 1 | R | `Settings/SettingsStore.swift:36-45`, `AppSettings.swift:28-49` | Любая ошибка декодирования слота `appSettings.v2` (неизвестный enum-case, битый JSON, несовместимое поле) валит `AppSettings.init(from:)` → `load()` уходит в `migrateLegacy` (legacy-ключи уже удалены) → возвращает дефолты и **перезаписывает слот**, теряя все настройки (словарь, профили, переводчик). | Слот создан → подменить `"polishLevel":"future"` / обрезать JSON → перезапуск: всё сброшено. Даунгрейд с версии с новым enum-case. |
| 2 | P | `Settings/SettingsStore.swift:133-141`, `KeychainStore.swift` | Очищенный API-ключ «воскресает» из Keychain: миграция копирует ключ в `FileSecretStore`, но не удаляет из Keychain; после очистки `storedKey == nil` → при следующем запуске ключ снова подтягивается из Keychain и пишется в `secrets.json`. | Ключ из ≤0.8 → запуск → очистить поле API key → перезапуск → ключ снова на месте. |
| 3 | P | `ModelManager.swift:446-455`, `:301-303`, `:550-555`, `:641-655` | Path traversal в имени кастомной модели: `url.lastPathComponent` декодирует `%2F` в `/`; `../../../../evil.gguf` выводит путь за пределы `modelsDirectory`. `downloadModel`/`delete` перезапишут/удалят файл вне каталога. | URL `https://example.com/..%2F..%2F..%2F..%2Fevil.gguf` → download/delete. |
| 4 | P | `ModelManager.swift:403-421`, `:677-713`, `ModelCoordinator.swift:128-149` | Устаревшие колбэки `URLSession` после `cancel()` не привязаны к текущему task/modelID: `NSURLErrorCancelled` отменённой загрузки A сбрасывает состояние новой загрузки B (`downloadPlan` и т.д.). | Скачать A → Cancel → сразу скачать B → колбэк отмены A затирает B. |

## Medium

| # | Src | Где | Баг |
| --- | --- | --- | --- |
| 5 | R | `Dictation/TextTransformRunner.swift:32-55` | 3 warning компилятора `SendableClosureCaptures` (станет ошибкой в Swift 6); класс не изолирован на `@MainActor` (гонка `generation`/`activeTask` при вызове не с main); нет `deinit`-отмены и `Task.checkCancellation()` до старта операции. |
| 6 | P | `TranslatorService.swift:192-200` | Ретрай Apple Translation глотает отмену: `CancellationError` попадает в общий `catch`, `try? Task.sleep` возвращается сразу, цикл делает повторный перевод. Плюс нет таймаута у Apple Translation. |
| 7 | P | `HotkeyMonitor.swift:71-79` | Смена trigger key во время активной (особенно hands-free) записи: `didSet` сбрасывает `isDown`/lock, но не вызывает `onRelease` — запись висит до 5-минутного лимита. |
| 8 | P | `HotkeyMonitor.swift:263-287`, `DictationCoordinator.swift:182-183, 134-140` | Double-tap с тапами 0.26–0.32 с: `maxQuickTapDuration=0.32`, а координатор игнорирует `<0.25`; второй тап ставит `isLocked=true` без записи, следующий тап проглатывается. |
| 9 | P | `HotkeyMonitor.swift:223-229, 295-315` | После Esc-отмены `lastPressAt` не очищается → отпускание клавиши в пределах 0.32 с + следующее нажатие в пределах 0.4 с даёт случайный hands-free lock. |
| 10 | P | `TranscriptionEngine.swift:75-101`, `ModelCoordinator.swift:55, 81-108` | Ошибка загрузки новой модели откатывает движок на старую, но `state.modelReady=false`/`load_error` остаётся; `activeModelID` уже новая. Хоткей молча игнорируется (`!engine.isReady` ложно). |
| 11 | P | `AudioRecorder.swift:180-240` | `stop()` → немедленный `start()`: drain старого stop забирает и `finish()`-ит новый resampler; новый аудиобуфер уходит в старый stop, новая запись без сэмплов. |
| 12 | P | `AudioFile.swift:7, 42-49, 99` | `AudioFile.load` материализует весь файл в памяти (до 4 ч ≈ 0.9 ГБ PCM) — риск OOM на длинных файлах. |
| 13 | P | `ModelManager.swift:515-529` | `importLocalModel` перезаписывает файл существующей (в т.ч. встроенной) модели до проверки совпадения имён; импорт файла с именем built-in подменяет его на диске. |
| 14 | P | `ModelManager.swift:138-170, 487-502, 588-675` | У 3 встроенных моделей нет SHA-256; нет валидации редиректов (`willPerformHTTPRedirection`) для custom/встроенных URL. |
| 15 | P | `TranscriptionEngine.swift:140-144, 407-412, 451-459`, `AudioFile.swift:109-156` | `modelMaxAudioSeconds`/`supportsLongForm` не применяются к live-диктовке и не полностью к файлам; при малом `sessionMaxAudioSeconds` чанк может превысить лимит. |
| 16 | P | `TranslatorService.swift:351-369, 404-413` | Bearer-ключ уходит по удалённому `http://` endpoint — проверка `isInsecureRemoteEndpoint` только предупреждает, запрос всё равно отправляется. |
| 17 | P | `UpdateChecker.swift:66-85` | `lastCheckKey` пишется до проверки результата: один 403/500/битый JSON блокирует автопроверки на 24 ч. |
| 18 | P | `UpdateChecker.swift:36-42`, `AppComposition.swift:210-217` | При попадании в 24-часовой кэш `completion` не вызывается → после перезапуска баннер/пункт обновления пропадает до следующего дня. |
| 19 | P | `HistoryStore.swift:164-171` | Повреждённый `stats.json` пересчитывается только по текущему кольцу ≤300 записей и перезаписывается — lifetime-статистика теряется. |
| 20 | P | `AppCommandRouter.swift:96-98`, `ScratchpadPanel.swift:91-145` | Scratchpad можно открыть во время диктовки (в отличие от Quick History): он забирает фокус, и вставка уходит в окно Ruspher, а не в исходное приложение. |
| 21 | P | `QuickHistoryPanel.swift:31-35, 108-118` | `previousApp` обнуляется, если frontmost — сам Ruspher (открытие из настроек/меню): выбор записи вставляет текст в окно Ruspher. |
| 22 | P | `CrashRecoveryStore.swift:34-58, 60-76` | `pending.f32` и `pending.json` пишутся раздельно (`try?`), `sampleCount` не сверяется с размером pcm → неконсистентный/чужой клип при восстановлении. |
| 23 | P | `TranslatorSettingsView.swift:336-357` | `ApplePackDownloadButton`: `@State configuration` создаётся под первую пару; при смене пары кнопка «Download pack» качает/инвалидирует старую пару. |
| 24 | P | `TranslatorSettingsView.swift:118-121, 290-298` | `refreshPackStatus()` не проверяет `Task.isCancelled` после `await` — устаревшая задача пишет `packStatus`/сбрасывает `isCheckingPack` под новую пару. |
| 25 | P | `TranslatorSettingsView.swift:266-268, 300-325` | Результат test-перевода подписывается текущей парой, а не парой запуска; не отменяется при смене настроек/уходе с экрана. |
| 26 | P | `LLMSettingsView.swift:283-291, 312-317` | В `fetchModels()` ранний `return` (невалидный URL/отмена) не сбрасывает `isLoadingModels=false` — спиннер и заблокированная Refresh навсегда. |
| 27 | P | `GeneralSettingsView.swift:48-55` | Кнопка «Download» у активной модели не учитывает `state.modelLoading`; во время загрузки/ошибки уже скачанной модели предлагает Download вместо спиннера/Reload. |
| 28 | P | `DictionarySettingsView.swift:100-117`, `ReplacementEngine.swift:4-7` | `Replacement` с `var id = UUID()` требует ключ `id` при декодировании: JSON `[{"from":"a","to":"b"}]` не импортируется. Нужен кастомный `init(from:)` с `decodeIfPresent(id)`. |
| 29 | P | `StatsView.swift:428-429, 138` | «Peak» в недельной карточке берётся из `bestDayWords` по всей истории (lifetime), а не по `lastSevenDays`. |
| 30 | P | `StatsView.swift:209-211` | `stats` — computed property: `DictationStats.compute` вызывается на каждый доступ (десятки раз за рендер) + на каждый `hoveredStatsDayID`. |
| 31 | P | `HistorySettingsView.swift:67-70` | Поиск истории в настройках ищет только `entry.text` (не `originalText`/`appName`/`translationPair`) и не триммит запрос. |
| 32 | P | `TranslatorService.swift:390-392` | HTTP-тело ошибки (до 240 символов) попадает в лог и overlay — может содержать эхо пользовательского текста. |
| 33 | P | `KeychainStore.swift:145-151, 124-134` | Повреждённый `secrets.json` читается как `[:]`; следующий `set` перезаписывает файл только одним ключом. |
| 34 | P | `LaunchAtLogin.swift:5-21`, `WindowRouter.swift:67-73` | Статус `.requiresApproval` трактуется как выключено: тумблер сам возвращается в off без сообщения пользователю. |
| 35 | P | `HistoryStore.swift:158-172` | `load()` не применяет `limit` к загруженным записям — избыток остаётся до первого `add()`. |
| 36 | P | `main.swift:103-107`, `AppComposition.swift:105-109, 132`, `DesignPreviewRunner.swift` | `--preview` без режима или с неизвестным режимом отключает хоткеи и не показывает окно — status-item приложение без управления. |
| 37 | P | `main.swift:14-15, 61-62, 92-93` | `--transcribe`/`--snapshot`/`--insert` без аргумента молча запускают GUI вместо ошибки использования. |
| 38 | P | `L10n.swift:28-34`, `SettingsStore.swift:41-44`, `main.swift` | CLI-режимы не читают язык из `appSettings.v2` (legacy-ключ удалён) — вывод на системном языке, а не на выбранном. |
| 39 | P | `HistoryStore.swift:140-147` | `delete(_:)` не пересчитывает/не уменьшает `aggregates` (удалённая запись навсегда в статистике). |
| 40 | P | `DesignSystem.swift:76, 112` + вьюхи | `palette.muted` ниже WCAG AA (3.18–4.12:1), используется для мелкого текста 11–13pt; `opacity(0.82)` усугубляет. |

## Low (кратко)

- `PermissionsCoordinator` без `deinit`-инвалидации таймера; `HotkeyWiring.restartListening()` — мёртвый код; `WindowRouter.onOnboardingWindowClosed` не вызывается при программном `close()`; `refreshOnboardingTitle()` мёртвый.
- `AppComposition.init(defaults:)` не пробрасывает `defaults` в `AppState` (тестовый шов не работает).
- `DictationCoordinator`: окно после завершения LLM-трансформации (во время `insertAsync`) не отменяется по Esc; `copyLastTranscript` не проверяет фазу; `insertTextOrCopy` может показать `overlay.message` во время записи.
- `AudioClipRetention` не потокобезопасен вне main/workQueue; старый expiry-work не сверяет актуальность; `AudioRecorder` tap-callback аллоцирует на render-thread и может потерять хвост при stop.
- `GlobalHotkey` передаёт `passUnretained(self)` в Carbon handler и не снимает его в `deinit`; `AudioDucker.restoreSync` задедлоится при вызове из своей очереди.
- `AudioRecorder.stop()` при неактивной записи вызывает completion синхронно.
- `ModelManager`: локально импортированная модель 1 КБ–5 МБ считается отсутствующей (`minBytes` расходится с `isPresent` >5 МБ); частичные файлы bundle не чистятся, resume только in-memory для одиночного файла; `deleteModel` может удалить активную модель во время диктовки; гонка персистентности `customModels`.
- `TranscriptionEngine.deinit` не освобождает C-ресурсы TinyASR.
- `TranslatorService`: нет ретраев у OpenAI-пути; промпты склеивают инструкцию и пользовательский текст без разделителей (prompt injection); `stripReasoningAndWhitespace` может срезать легитимные ``; сравнение версий ломается на prerelease-тегах.
- `FileSecretStore`: `chmod 0600` делается после записи; при сбое между шагами права остаются по умолчанию.
- `HistoryStore`: ошибки записи проглатываются `try?` без лога; при битом `history.json` история теряется при следующем `add`.
- `QuickHistory`: локальный keyMonitor не снимается в `deinit`; Return перехватывается во время IME-композиции; onHover может дёргать scrollTo; возможное двойное срабатывание Insert+Copy по кнопке.
- `Scratchpad`: `TextEditor` не получает first responder.
- `AppProfile.applyTrailingPeriodRule(".")` возвращает `""` (и теряет `\n` при trim).
- UI-мелочи: `LLMSettingsView` показывает search-placeholder вместо Loading; авто-запрос `/models` шумит ошибкой при выключенной Ollama; ошибка Launch at Login висит в `lastError` после успеха; ошибки формы Custom model вне видимой области; About не очищает `availableUpdate` при `.failed`; `hoveredStatsDayID` не сбрасывается при уходе со Stats; `settingsQuery` не сбрасывается; Clear all без подтверждения; Dictionary Export при пустых правилах и stale-статус; локализация Endpoint/API key захардкожена, `.relative` дата по системной локали; иконки без `accessibilityLabel`; `debug`-сборка содержит 3 warning (`SendableClosureCaptures`).
- `main.swift` CLI: `--preview` без режима/с неизвестным режимом; отсутствующие аргументы запускают GUI; язык из v2 не применяется.
- Тесты: слабые/тавтологичные (`testAudioRetentionMemoryPressureInstallIsIdempotent`, `testRecordingSessionDefaults`, `testTextProcessorReflectsNewRulesWithoutState`), `SettingsStoreTests` мутирует глобальный `L10n`, async-тесты с фиксированными sleep; не покрыты оркестрация `DictationCoordinator`, `StatusMenuController`, `WindowRouter`, `PermissionsCoordinator`, `AppComposition`, `AppCommandRouter.handle(url:)`, AX/clipboard пути `TextInserter`, битый/частичный JSON `SettingsStore`.
- `docs/refactoring/README.md`: неточно про создание `AppComposition` (создаётся при инициализации `AppDelegate`, не в `didFinishLaunching`).

## Вывод

- **Blocker нет.** Регрессий happy-path от рефакторинга не найдено; единственная
  содержательная регрессия — #1 (жёсткий декод v2-слота).
- **4 high**: #1 (R), #2, #3, #4 (все P).
- **Рекомендуемый первый батч фиксов:** #1 (толерантный декод по полям +
  бэкап битого слота + не перезаписывать дефолтами), #2 (удалять Keychain-запись
  после миграции + флаг миграции), #3 (нормализовать имя файла / не пускать
  `/`), #4 (проверка task/modelID в URLSession delegate), #5 (Sendable/MainActor
  и deinit в `TextTransformRunner`), #28 (`decodeIfPresent` для `Replacement.id`).