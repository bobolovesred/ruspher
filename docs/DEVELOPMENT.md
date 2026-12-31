# Development

## Build

```bash
swift build
swift test
./build_app.sh            # dist/Ruspher.app
./build_app.sh --install  # собрать и положить в /Applications
./make_dmg.sh             # dist/Ruspher.dmg
```

`dist/Ruspher.app` — приложение, `dist/Ruspher.dmg` — установочный образ. Модели в репозиторий не входят: при первом запуске GigaAM-v4 скачивается в `~/Library/Application Support/Ruspher/models/gigaam-v4-e2e-rnnt-Q8_0.gguf`. Остальные встроенные пресеты и свои GGUF/BIN лежат в той же папке.

## Архитектура

Краткая карта после рефакторинга и журнал изменений — в [docs/refactoring/README.md](refactoring/README.md).
Основные каталоги:

- `Sources/Ruspher/App/` — композиция, меню, окна, права, хоткеи, preview.
- `Sources/Ruspher/Settings/` — `AppSettings` + `SettingsStore` (слот `appSettings.v2`) и миграция секрета.
- `Sources/Ruspher/Text/` — замены, голосовые команды, сниппеты, `TextProcessor`.
- `Sources/Ruspher/Dictation/` — координатор и его компоненты (`TextTransformRunner`, `AudioClipRetention`, `RecordingSession`).
- `Sources/Ruspher/Insertion/` — `TextInserter` (AX/clipboard) и `InsertionStrategyCache`.
- Тесты — `Tests/RuspherTests/` (несколько файлов по доменам).

## Модели

Пресеты описаны в `Sources/Ruspher/ModelManager.swift` (`ModelPreset.builtIn`). Встроенные: GigaAM-v4, TinyASR RU · EN · UK (`en-ru-uk.tzf` + VAD/paragraph/LID файлы, скачиваются одним бандлом), Parakeet TDT v3, Whisper Large v3 Turbo, Whisper Small, Qwen3-ASR. Выбор и скачивание — **Настройки → Модели** или подменю модели в menu bar; активная модель хранится в `UserDefaults` под ключом `activeModelID`, свои — в `customModels`.

TinyASR-модели имеют расширение `.tzf` и обслуживаются отдельным бэкендом в `TranscriptionEngine` (C API из `Vendor/TinyASR`, статическая библиотека `libtinyasr.a`). Пересобрать библиотеку из закреплённого коммита: `./scripts/build_tinyasr.sh` (нужен Rust). Gzip-распаковка при скачивании — через `ruspher_gunzip_file` в `Vendor/TinyASR/src/bridge.c`.

Пользователь может добавить модель по прямой HTTPS-ссылке на GGUF или импортировать локальный `.gguf`/`.bin`. При импорте файл копируется в папку моделей, поэтому исходник можно потом удалить. Перед загрузкой `TranscriptionEngine` проверяет, что файл содержит ASR-роль (`model.roles.contains(.asr)`).

## Release

Версия берётся из `Resources/Info.plist`.

1. Обновите `CFBundleShortVersionString` и `CFBundleVersion`.
2. Подготовьте двуязычные release notes (RU + EN) по шаблону `docs/RELEASE_NOTES.md` с нормальным описанием изменений вместо сырых commit-сообщений (можно передать свой файл через `--notes-file`). Плейсхолдеры: `{{VERSION}}`, `{{DMG}}`, `{{SHA256}}`, `{{CHANGELOG}}`.
3. Закоммитьте и запушьте изменения.
4. Запустите `./scripts/release.sh`.
5. Если `./scripts/release.sh` подставил сырые `git log`-строки через `{{CHANGELOG}}`, обновите описание релиза через `gh release edit v<version> --notes-file ...` в формате прошлых релизов (RU + EN).

Скрипт собирает `.app`/`.dmg`, считает SHA-256, ставит тег `v<version>`, пушит его и создаёт GitHub Release с DMG и checksum. `--dry-run` собирает всё, но ничего не публикует.

## CLI

```bash
# Распознать WAV (16 kHz mono)
.build/debug/Ruspher --transcribe /tmp/test.wav

# Параметры активной модели и лимиты сессии
.build/debug/Ruspher --model-info

# Один кадр Metal-сферы в PNG
dist/Ruspher.app/Contents/MacOS/Ruspher --snapshot /tmp/orb.png recording 3 0.35

# Превью интерфейса
dist/Ruspher.app/Contents/MacOS/Ruspher --preview recording
dist/Ruspher.app/Contents/MacOS/Ruspher --preview transcribing
dist/Ruspher.app/Contents/MacOS/Ruspher --preview settings
dist/Ruspher.app/Contents/MacOS/Ruspher --preview models
dist/Ruspher.app/Contents/MacOS/Ruspher --preview onboarding

# Проверка вставки и Accessibility (сначала сфокусируйте поле)
dist/Ruspher.app/Contents/MacOS/Ruspher --insert "test"
dist/Ruspher.app/Contents/MacOS/Ruspher --ax-dump
```

## Вставка текста

`TextInserter` работает в таком порядке:

1. Находит focused AX-элемент: системный, затем focused-элемент приложения (нужно для Qt/Telegram).
2. Если `AXSelectedText` settable — вставляет туда и проверяет, что `AXValue` реально изменился.
3. Иначе, если `AXValue` settable — вставляет в значение по текущему selection и перечитывает поле.
4. Иначе — clipboard + синтетический `⌘V`. Если включён Secure Input, текст остаётся в буфере.

`--ax-dump` печатает роль поля, размеры и флаги `settable`, но не сам текст.

## Metal-рендерер

- `Sources/Ruspher/Metal/CrystalRenderer.swift` — проходы, uniform-структуры, симуляция.
- `Sources/Ruspher/Metal/CrystalSimulation.swift` — детерминированные данные пыли/пучков и палитра.
- `Resources/Shaders/Crystal.metal` — field, dust, composite; компилируется в runtime через `makeLibrary(source:)`.
- Сцена: 256×256 `RGBA16F`, 3200 point-спрайтов, 60 fps только пока оверлей активен.
- Интерактивный `stir`-проход не портирован: приложение работало с `interactive: false`.

## Диагностика

Лог: `~/Library/Logs/Ruspher.log`. Распознанный текст в лог не пишется.

История: `~/Library/Application Support/Ruspher/history.json`.

Если Accessibility «залип»:

```bash
tccutil reset Accessibility dev.ruspher.Ruspher
open dist/Ruspher.app
```
