# Фаза 3. DictationCoordinator

## Проблема

`DictationCoordinator` (1085 строк) держит в себе:

1. фазу и флаги записи (`phase`, `dictationTranslateMode`, `dictationCommandMode`,
   `commandSelectedText`, `heardVoiceInRecording`, `hitRecordingLimit`, …);
2. кэш последнего аудио с TTL 15 минут и обработкой memory pressure;
3. три почти идентичных async-пайплайна (`runTranslation`, `runCommand`, `runPolish`):
   `activeTranslationTask?.cancel()`, `Task { ... }`, `Task.checkCancellation()`,
   проверка `activeOperationID`, сброс статуса, логирование, `NSError`-форматирование,
   `MainActor.run`, `finishInsertion` / error message;
4. файловую транскрипцию, recovery, re-transcribe, translate-last;
5. `finishInsertion` (история, recovery, вставка, оверлей, звук, ошибки).

## Шаги

### 3.1. `DictationTypes.swift`

- `enum DictationPhase { case idle, recording, transcribing }` (как сейчас).
- `struct RecordingSession`: `operationStart`, `startedAt`, `appName`, `bundleID`,
  `translateMode`, `commandMode`, `selectedText`, `hitRecordingLimit` — заменяет
  одноимённые поля координатора. Сбрасывается одним методом.
- `struct LastAudioCapture` (уже есть) переезжает сюда.
- `final class CancellationFlag` переезжает сюда.

### 3.2. `AudioClipRetention.swift`

Выделить кэш последнего аудио:

```swift
final class AudioClipRetention {
    var capture: LastAudioCapture? { get }
    var hasAudio: Bool { get }
    func retain(_ capture: LastAudioCapture)
    func clear()
    func installMemoryPressureHandler()
    var onExpire: (() -> Void)?   // координатор вызывает onMenuRefresh
}
```

- TTL 15 минут, `DispatchWorkItem` отменяется при новом клипе/очистке.
- Memory pressure → `clear()`.
- Инжектируемый `retentionSeconds` и `queue` для тестов (или `scheduler`-абстракция).

### 3.3. `TextTransformRunner.swift`

Один общий async-раннер для translate / command / polish:

```swift
struct TextTransformResult {
    let text: String
    let originalText: String?
    let translationPair: String?
    let warningMessage: String?
    let preserveFormatting: Bool
}

final class TextTransformRunner {
    typealias Operation = (_ isCancelled: @escaping () -> Bool) async throws -> String

    init(logPrefix: String)
    func run(
        operation: @escaping () async throws -> String,
        onSuccess: @escaping (String) -> Void,
        onCancellation: @escaping () -> Void,
        onFailure: @escaping (Error) -> Void
    )
    func cancel()
    var hasActiveTask: Bool { get }
}
```

- Гарантирует: отмену предыдущей задачи, `Task.checkCancellation()`, единый лог
  ошибок (`domain#code localizedDescription`), вызов ровно одного из колбэков на
  главном потоке.
- Проверка `activeOperationID` остаётся в координаторе (колбэк проверяет токен и
  игнорирует устаревший результат).
- `runTranslation` / `runCommand` / `runPolish` становятся короткими методами
  координатора, которые описывают только **что** сделать (вызов сервиса, fallback
  и параметры `finishInsertion`), а жизненный цикл задачи — на раннере.

### 3.4. Разбиение файла

- `DictationCoordinator.swift` — состояние, hotkey-действия, begin/end/cancel.
- `DictationCoordinator+Actions.swift` — paste/copy/translate-last/retranscribe/recover/file.
- `DictationCoordinator+Transform.swift` — translate-command-polish через `TextTransformRunner`.
- `finishInsertion` / ошибки / `scheduleSilenceHint` / `scheduleRecordingLimit` —
  приватные хелперы в основном файле или `+Lifecycle`.

Каждый extension — логическая группа, не «просто чтобы файл был меньше».

### 3.5. Швы для тестов

- `AudioClipRetention` тестируется напрямую (retain, clear, TTL с маленьким значением).
- `TextTransformRunner` тестируется с фейковыми async-операциями:
  - успех → `onSuccess` на главном потоке, `hasActiveTask == false`;
  - отмена → `onCancellation`, ошибка `CancellationError` не уходит в `onFailure`;
  - новый запуск отменяет предыдущий (`onCancellation` у старого);
  - ошибка → `onFailure` с исходной ошибкой.
- `RecordingSession` — unit-тесты сброса флагов.

## Риски

- Порядок вызовов `overlay.show/hide/message` и `phase` важен для UI — сохранять 1:1.
- `activeTranslationTask` используется `cancelDictation(allowDuringTranscription:)` —
  заменить на `transformRunner.hasActiveTask` / `cancel()`.
- `activeFileCancelFlag` остаётся отдельным полем координатора (файловая транскрипция
  не идёт через LLM-раннер).

## Критерии готовности

- [x] Координатор не содержит трёх копий `Task { ... }` пайплайна.
- [x] Кэш аудио и его таймеры — отдельный тестируемый тип.
- [x] Флаги записи собраны в `RecordingSession` и сбрасываются одним методом.
- [x] `DictationCoordinator` разбит на основной файл + логические extension'ы.
- [x] `swift build && swift test` зелёные, поведение не изменено.
