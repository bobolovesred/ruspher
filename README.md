<div align="center">

# Ruspher

**Локальная офлайн-диктовка для macOS**

Зажмите клавишу, скажите фразу, отпустите — текст появится прямо у курсора.<br>
Всё работает на Apple Silicon через Metal. Без облака, аккаунтов и подписок.

<p>
  <strong>Русский</strong> · <a href="README.en.md">English</a>
</p>

<p>
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-Metal-5E4AE3?style=flat-square" alt="Apple Silicon Metal">
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/License-MIT-2DA44E?style=flat-square" alt="MIT License">
</p>

<p>
  <img src="docs/hero.png" width="100%" alt="Ruspher — нативный Metal-индикатор">
</p>

</div>

---

## Зачем это нужно

Встроенная диктовка macOS часто ошибается в русской речи и плохо дружит с техническими терминами, а облачные аналоги отправляют голос на сторонние серверы и просят подписку.

**Ruspher** запускает современные ASR-модели локально через `transcribe.cpp` и Metal: быстро, тихо и полностью приватно. Аудио записывается в память, распознаётся на вашем Mac и никуда не отправляется.

## Демо

**Обычная диктовка** (`Правый ⌥`):

<p align="center">
  <img src="docs/demo.gif" width="100%" alt="Демонстрация диктовки Ruspher">
</p>

**Режим переводчика** (`Правый ⌥ + ⇧`, `RU → EN` офлайн через Apple Translation):

<p align="center">
  <img src="docs/demo-translate.gif" width="100%" alt="Демонстрация режима переводчика Ruspher">
</p>

## Возможности

- **Работает в любом приложении.** Вставка через Accessibility API (`AXSelectedText` / `AXValue`) выполняется на фоновой очереди с проверкой асинхронного применения и кэшированием рабочей стратегии по `bundleID` — быстро, без фризов оверлея и без дублей в Telegram, Chrome, Electron-приложениях и обычных полях. Если AX недоступен, падает на буфер обмена + `⌘V` и возвращает прежний буфер.
- **Умная обработка текста.** Автопробелы, подстройка регистра к окружающему тексту (с защитой заглавных терминов из словаря), замены слов (поддерживаются `\n` и `\t`), голосовые команды «новая строка» и «новый абзац».
- **Несколько моделей на выбор.** Переключение прямо из menu bar или настроек без перезапуска, плюс загрузка своих `.gguf`/`.bin` по ссылке или с диска с проверкой формата `GGUF` и поддержкой `SHA-256`.
- **Удобное управление.** Hold-to-talk на выбранной клавише-модификаторе, двойное нажатие для режима hands-free, системный хоткей `⌃⌥Space` и чистая отмена по `Esc` через `CGEventTap` (не пробрасывает `Esc` в активное приложение).
- **Комфортная запись.** Приглушение системного звука на время диктовки (учитывает ручное изменение громкости), выбор конкретного микрофона и предупреждение, если микрофон молчит.
- **Нативный Metal-индикатор.** Компактная сфера у каретки реагирует на уровень голоса и меняет акцентный цвет под активную модель. Без WebKit и JavaScript.
- **Режим переводчика (`Правый ⌥ + ⇧` / `⌃⌥T`).** Говорите на одном языке — у курсора сразу появится перевод (`RU → EN`, `EN → RU`, `DE`, `ES`, `FR`, `ZH`, `JA`). Работает офлайн через **Apple Translation** (macOS 26+, 0 МБ в приложении, с автоповтором при холодном старте) или через локальный/удалённый **Ollama / OpenAI-compatible** сервер (`TranslateGemma`, `Gemma 4`, `Hy-MT2`, OpenRouter; API-ключ хранится локально в приватном файле `0600`). В истории сохраняются и перевод, и оригинал.
- **Быстрая история и повторная вставка.** Локальный журнал диктовок с поиском, компактный HUD-пикер по `⌃⌥H`, повторная вставка последней фразы по `⌃⌥V`, статистика, тихая проверка обновлений и двуязычный интерфейс (`Русский` / `English`, переключение на лету в настройках).

## Поддерживаемые модели

| Модель | Языки и особенности | Квантование | Размер |
| :--- | :--- | :---: | :---: |
| **GigaAM-v4** *(по умолчанию)* | Русский, пунктуация и регистр · Sber | `Q8_0` | 243 МБ |
| **TinyASR RU · EN · UK** | RU + EN + UK, автоопределение языка, пунктуация · Telegram | `INT4` | 40 МБ |
| **Parakeet TDT v3** | RU, EN + 25 языков, очень быстрая · NVIDIA | `Q8_0` | 705 МБ |
| **Whisper Large v3 Turbo** | 99 языков, высокая точность · OpenAI | `Q5_K_M` | 591 МБ |
| **Whisper Small** | 99 языков, компактная · OpenAI | `Q8_0` | 257 МБ |
| **Qwen3-ASR 0.6B** | Мультиязычная · Alibaba | `Q8_0` | 811 МБ |

Свои модели в форматах `.gguf` и `.bin` можно подключить в **Настройки → Модели**. Все файлы хранятся локально в `~/Library/Application Support/Ruspher/models`.

## Установка

**Требования:** macOS 14+, Apple Silicon, Xcode Command Line Tools.

### Сборка из исходников

```bash
git clone https://github.com/bobolovesred/ruspher.git
cd ruspher
./build_app.sh --install
open -a Ruspher
```

Чтобы просто собрать приложение в `dist/Ruspher.app` без копирования в `/Applications`, запустите `./build_app.sh`.

При первом запуске откроется онбординг: выдайте доступ к **Микрофону** и **Accessibility** (нужен для глобального хоткея и вставки текста) и скачайте модель по умолчанию.

## Управление

| Действие | Как вызвать |
| :--- | :--- |
| Говорить (hold-to-talk) | Зажать клавишу-триггер *(по умолчанию правый `⌥`)* |
| Диктовка с переводом | Правый `⌥ + ⇧` *(в любом порядке, можно дожать `⇧` во время записи)* |
| Режим hands-free | Двойное нажатие на триггер *(ещё одно нажатие завершает запись)* |
| Переключить запись | `⌃⌥Space` |
| Переключить перевод | `⌃⌥T` |
| Вставить последнюю диктовку | `⌃⌥V` |
| Быстрая история (HUD) | `⌃⌥H` |
| Режим команды (LLM) | `⌥/` |
| Черновик (Scratchpad) | `⌃⌥N` |
| Отменить запись | `Esc` |

Клавишу-триггер можно сменить в **Настройки → Основные**: доступны правый/левый `⌥`, правый `⌘`, `Fn`, правый `⇧` и левый `⌃`.

## Как это устроено

```text
AVAudioEngine (выбранный микрофон, hardware rate)
  └─▶ ресемплинг в 16 kHz mono
        └─▶ transcribe.cpp (Metal)
              └─▶ замены + голосовые команды
                    └─▶ TextInserter (AX → async verify → clipboard fallback)
```

- **`OverlayPanel` / `CrystalRenderer`** — прозрачная `NSPanel` у текстовой каретки с 3-проходным Metal-шейдером (`field` → `dust` → `composite`).
- **`HotkeyMonitor` / `GlobalHotkey`** — глобальный перехват клавиши-триггера (hold + double-tap hands-free), `Esc` через `CGEventTap` (с fallback на `NSEvent`) и Carbon-хоткеи (`⌃⌥Space`, `⌃⌥V`, `⌃⌥H`, `⌃⌥T`).
- **`TranslatorService`** — офлайн-перевод через Apple Translation (macOS 26+, retry при транзиентных сбоях) или OpenAI-compatible сервер (Ollama / LM Studio / OpenRouter / `llama-server`).
- **`KeychainStore` / `FileSecretStore`** — хранение API-ключа переводчика в приватном файле `0600` в Application Support с автомиграцией из macOS Keychain и `UserDefaults`.
- **`ModelCoordinator` / `ModelManager`** — жизненный цикл, скачивание, проверка заголовка `GGUF` / `SHA-256` и локальный импорт моделей.

- **`QuickHistoryPanel`** — быстрый HUD-пикер последних 12 диктовок.
- **`AudioDucker`** — мягкое снижение громкости на время записи с восстановлением после остановки.

## Ограничения

- Распознавание запускается после окончания фразы — потокового вывода слов в реальном времени нет.
- Максимальная длительность одной диктовки — 5 минут.
- Приложение собирается без нотаризации Apple (при первом запуске из DMG может понадобиться открыть через правый клик → **Open**).

## Разработка

```bash
swift build
swift test
.build/debug/Ruspher
```

Подробности по сборке, диагностике (`--ax-dump`, логи `~/Library/Logs/Ruspher.log`) и выпуску релиза одной командой (`./scripts/release.sh`) — в [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Лицензии

Код **Ruspher** распространяется под лицензией [MIT](LICENSE). Встроенный движок **TinyASR** распространяется под GPL-3.0 — при распространении сборок с ним учитывайте требования GPL-3.0.

Используемые компоненты и модели:
- [transcribe.cpp](https://github.com/Beingpax/Transcribe-cpp-swift) (`TranscribeCpp`) — MIT
- [TinyASR](https://github.com/dkaraush/tinyasr) и модель `en-ru-uk` © Telegram Messenger — GPL-3.0 ([лицензия](Resources/ThirdParty/TINYASR_LICENSE.md))
- **GigaAM-v4** © Sber — MIT
- **Parakeet TDT v3** © NVIDIA — CC BY 4.0
- **Whisper** © OpenAI — MIT / Apache 2.0
- **Qwen3-ASR** © Alibaba — Apache 2.0
- **CrystalizedBall** © David Haz — MIT + Commons Clause ([текст лицензии](Resources/ThirdParty/REACT_BITS_LICENSE.md))
