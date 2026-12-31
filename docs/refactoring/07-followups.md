# 7. Бэклог: найденные баги и гонки (не входили в рефакторинг)

Во время анализа кода найдены потенциальные баги. Рефакторинг выполнен **без
изменения поведения**, поэтому они осознанно не исправлялись молча. Ниже —
список для отдельных PR с тестами, по убыванию приоритета.

## Высокий приоритет (гонки / потеря данных)

1. **`finishInsertion` completion без токена операции** (`DictationCoordinator.swift`).
   Колбэк `TextInserter.insertAsync` не проверяет `activeOperationID`: устаревшая
   вставка может выставить `phase = .idle`, скрыть overlay или показать сообщение
   поверх новой операции. Нужно захватить `operationID` и проверять его (или
   перевести на `TextTransformRunner`-подобную генерацию).
2. **`recorder.onError` / `onLevel` / `start(false)` не привязаны к токену записи.**
   Поздний колбэк отменённой записи может сбросить `hotkey.resetLock()`, сбросить
   фазу/UI новой записи или выставить `heardVoice` у новой сессии. Привязать к
   `RecordingSession.startedAt` (или UUID токену).
3. **`retranscribeLast`: нет проверки фазы после асинхронной загрузки модели.**
   Пока грузится модель, `phase` остаётся `.idle`; параллельно может стартовать
   другая операция, которую `runTranscription()` затем перетрёт. Добавить
   состояние/токен запроса и инвалидировать его при других действиях.
4. **`transcribeAudioFile`: нет повторной проверки `phase == .idle` после
   модального `NSOpenPanel.runModal()`.** Пока открыта панель, глобальный хоткей
   может начать запись — координатор перезапишет фазу и оставит запись висеть.
5. **`cancelDictation(allowDuringTranscription:)` чистит `recovery` для чужой
   операции.** Отмена `translateLast` или файловой транскрипции удаляет pending-клип
   от предыдущего краха. Нужен флаг `ownsRecovery` у операции.
6. **`hitRecordingLimit` — глобальный флаг.** После лимита записи остаётся `true`
   и может показать «лимит достигнут» в следующей операции (translate last /
   retranscribe). Переехал в `RecordingSession`, но всё ещё живёт до следующего
   `beginDictation`; правильно — держать в контексте конкретной операции.
7. **Отмена ASR в `.transcribing` невозможна.** `cancelDictation` отменяет только
   LLM-задачу или файловый `CancellationFlag`; одиночный `engine.transcribe`
   (живая диктовка, recovery, retranscribe) не отменяем, а очередь ASR serial.

## Средний приоритет

8. **`CrashRecoveryStore.hasPendingClip` не синхронизирован с очередью** записи/
   удаления; меню может кратко видеть stale-состояние после `clear()/save()`.
   Плюс `loadPending()` делает синхронное чтение с диска на main (до ~19 МБ).
9. **`insertTextOrCopy` completion показывает `overlay.message` даже во время
   записи**, скрывая индикатор `.recording`; также использует глобальные
   `autoSpace/smartCase` вместо профиля приложения.
10. **`overlay.message(autoHide:)`** сравнивает только текст и может скрыть
    повторное сообщение раньше срока — нужен токен сообщения.
11. **Отсутствие `onMenuRefresh()`** в `beginDictation` и в ветках ошибок/тишины
    ASR → пункты меню могут быть stale.
12. **`runTranslation` cancel-ветка** не сбрасывает `badgeStyle = .translation`
    (в отличие от command/polish).
13. **`print` вместо `Log.write`** в ASR-ошибке (`DictationCoordinator`) и
    `TranscriptionEngine`.
14. **`AudioClipRetention` / memory pressure**: `deinit` и защита от повторного
    `installMemoryPressureHandler` уже добавлены; `print` и прочие мелочи остаются.

## Низкий приоритет / улучшения

15. **`NSStatusItem` меню**: после рефакторинга `refreshMenu()` также обновляет
    пункт апдейта (раньше он обновлялся только в `scheduleUpdateCheck` и
    `rebuildStatusMenu`). Это небольшое улучшение поведения — при желании
    зафиксировать тестом.
16. **`TextInserter` sync/async расхождение**: `finalizeInsertSync` не учитывает
    `usedClipboard` (может записать в кэш `.clipboard` после late-AX успеха);
    `pasteViaClipboard` при таймауте 0.35 с возвращает оптимистичный `true`.
17. **`TextInserter+Accessibility`**: `insertViaAccessibility` всё ещё ~175 строк —
    можно разбить на `trySelectedText` / `tryValue` / общий результат.
18. **`SettingsStore`**: запись JSON-слота на каждое изменение текстовых полей
    (`translatorEndpoint`, `translatorModel`) — можно добавить debounce.
19. **`L10n`** всё ещё читает `UserDefaults.standard["appLanguage"]` в статическом
    инициализаторе — заменить на явную `L10n.configure(language:)` из AppState.
20. **`AppState`** остаётся единым `ObservableObject` для runtime/UI-состояния:
    можно распилить на `ModelRuntimeState` / `UpdateState` / навигацию или
    перейти на `@Observable` для точечной инвалидации вьюх.
