# Фаза 6. Тесты и качество

## Исходное состояние

- 39 тестов в одном файле `Tests/RuspherTests/RuspherTests.swift` (769 строк).
- Покрыты: замены, умный регистр, авто-пробел, ресемплер, история/статистика,
  хоткей-монитор, модели (частично), служебные хелперы.
- Не покрыты: персистентность настроек и миграции (кроме API-ключа), текстовая
  логика пост-обработки, async-пайплайны, кэш стратегий вставки, роутинг URL-схемы.

## План

1. Не ломать и не переписывать существующие тесты — они становятся регрессионной
   сеткой.
2. Новые тесты добавлять отдельными файлами по доменам:
   - `Tests/RuspherTests/SettingsStoreTests.swift` — миграция/round-trip/слот.
   - `Tests/RuspherTests/TextProcessingTests.swift` — движок замен, процессор,
     профили.
   - `Tests/RuspherTests/DictationComponentsTests.swift` — `TextTransformRunner`
     (успех/отмена/ошибка/замена задачи), `AudioClipRetention`, `RecordingContext`.
   - `Tests/RuspherTests/InsertionStrategyCacheTests.swift` — TTL, лимит, persist.
   - `Tests/RuspherTests/URLSchemeTests.swift` — разбор `ruspher://...` (если вынесен).
3. Тесты не зависят от реальных `UserDefaults.standard`, `NSPasteboard`, сети и
   Accessibility: только `UserDefaults(suiteName:)` с уборкой домена, in-memory
   secret store, фейковые часы/очереди.
4. Async-тесты — обычные `XCTestExpectation` / `async` тесты, без sleep где можно.

## Целевые цифры

| Область | Тестов |
| --- | ---: |
| Было | 39 |
| SettingsStore + AppState + миграция секрета | +7 |
| Text processing | +8 |
| Dictation components (runner/retention/session) | +10 |
| InsertionStrategyCache | +9 |
| URL router + onboarding preferences | +4 |
| Итого | **77** |

Файлы: `SettingsStoreTests.swift` (7), `TextProcessingTests.swift` (8),
`DictationComponentsTests.swift` (10), `InsertionStrategyCacheTests.swift` (9),
`AppRouterTests.swift` (4); общий хелпер — `TestSupport.swift`.

## Команды

```bash
swift build
swift test
```

CI (`.github/workflows/ci.yml`) уже запускает `swift build` и `swift test` на
macOS — новые тесты подхватятся автоматически.
