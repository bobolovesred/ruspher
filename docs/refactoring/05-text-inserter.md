# Фаза 5. TextInserter

## Проблема

`TextInserter.swift` (1001 строка) — статический enum, который содержит:

- кэш выбранной стратегии вставки по `bundleID` с TTL (24 ч для clipboard, 30 дней
  для AX), лимитом 200 записей, `NSLock` и сохранением в `UserDefaults.standard`;
- эвристики «терминалов» (`terminalBundleIDs`);
- чтение выделенного текста через AX;
- синхронную/асинхронную вставку, верификацию AX, clipboard-fallback с
  восстановлением буфера, антидубли (`lastInsertAt/PID/Char`);
- smart case, auto space, clipboard-хелперы;
- работу с `NSWorkspace`, `NSPasteboard`, `AXUIElement`.

Кэш стратегий — чистая и тестируемая часть, встроенная в статический глобал.

## Что выносим

### `Sources/Ruspher/Insertion/InsertionStrategyCache.swift`

```swift
enum InsertStrategy: String, Codable {
    case selectedText, value, clipboard
}

final class InsertionStrategyCache {
    init(defaults: UserDefaults, key: String = "insertStrategyCache",
         now: @escaping () -> Date = Date.init,
         clipboardTTL: TimeInterval = 24 * 60 * 60,
         axTTL: TimeInterval = 30 * 24 * 60 * 60,
         maxEntries: Int = 200)
    func strategy(for bundleID: String?) -> InsertStrategy?
    func save(_ strategy: InsertStrategy, for bundleID: String?)
    func removeAll()
}
```

- Переносит логику `cachedStrategy` / `saveStrategy` / `persistStrategyCacheLocked`
  без изменения формата хранения (совместимость с существующими данными).
- `TextInserter` получает `private static let strategyCache = InsertionStrategyCache(defaults: .standard)`
  и вызывает его методы.
- Формат `CachedStrategy` (strategy + updatedAt) сохраняется в формате `InsertStrategyCache.swift`.

### Остальная часть `TextInserter`

Минимально инвазивно:

- `InsertStrategy` теперь общий тип из `InsertionStrategyCache.swift`.
- `terminalBundleIDs` можно оставить (тест `testTextInserterDetectsTerminalBundleIDs`
  уже есть).
- Разбить файл на extension'ы по смыслу:
  - `TextInserter.swift` — публичный API (`insert`, `insertAsync`, `readSelectedText`,
    `copyToClipboard`, `isAccessibilityTrusted`, `applySmartCase`, `applyAutoSpace`);
  - `TextInserter+Accessibility.swift` — `insertViaAccessibility`, `focusedElement`,
    `stringAttribute`, `settable`-проверки, верификация;
  - `TextInserter+Clipboard.swift` — `pasteViaClipboard*`, `prepareClipboardText`,
    восстановление буфера.
- Длинную `insertViaAccessibility` (175 строк) разбить на приватные шаги:
  `resolveFocusedElement`, `trySelectedText`, `tryValue`, `verifyChange`.

## Тесты

- `InsertionStrategyCacheTests`:
  - save → strategy(for:) возвращает значение;
  - разные типы TTL (clipboard протухает через 24 ч, AX живёт 30 дней);
  - истечение удаляет запись;
  - лимит `maxEntries` вытесняет самые старые;
  - persist → новый экземпляр на тех же `UserDefaults` видит кэш;
  - `nil` bundleID игнорируется.
- Существующие тесты `TextInserter` (терминалы, smart case, auto space) остаются.

## Критерии готовности

- [x] Кэш стратегий — отдельный класс с инжектируемыми `UserDefaults` и часами.
- [x] Формат `UserDefaults`-слота не изменился (совместимость).
- [x] Файл разбит на публичный API + AX + clipboard extension'ы.
- [x] `insertViaAccessibility` разбита на читаемые шаги без изменения поведения.
