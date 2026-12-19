# Ruspher

Локальная диктовка для macOS на **GigaAM-v4** и других ASR-моделях. Офлайн, без облака и подписок.

<p align="center">
  <img src="docs/orb-recording.png" width="160" alt="Запись">
  <img src="docs/orb-transcribing.png" width="160" alt="Распознавание">
</p>

Ruspher превращает речь в текст в любом приложении: зажмите правый `⌥`, говорите, отпустите. Модель работает на Mac через Metal, аудио не покидает устройство.

## Возможности

- Русская диктовка с пунктуацией, регистром и числами.
- Пять моделей на выбор: GigaAM-v4, Parakeet TDT v3, Whisper Large v3 Turbo, Whisper Small и Qwen3-ASR. Переключение без перезапуска.
- Свои модели: GGUF/BIN по ссылке или локальный файл.
- Вставка в активное поле через Accessibility; для приложений вроде Telegram — проверка результата и clipboard fallback.
- Нативная Metal-сфера у каретки, реагирует на голос. Без WebKit и JS.
- История диктовок, поиск, словарь замен.
- Menu bar, онбординг, автозапуск.
- Запись до 5 минут; всё работает офлайн.

## Установка

Требования: macOS 14+, Apple Silicon, Xcode Command Line Tools.

```bash
./build_app.sh
open dist/Ruspher.app
```

Модель по умолчанию — GigaAM-v4 (243 МБ) — скачивается при первом запуске. Остальные модели и свои GGUF/BIN можно добавить в **Настройки → Модели**. Путь: `~/Library/Application Support/Ruspher/models`.

## Использование

- Правый `⌥` — говорить, пока клавиша зажата.
- `⌃⌥Space` — старт/стоп, `Esc` — отмена.
- При первом запуске разрешите микрофон и Accessibility.

## Как работает

- `AVAudioEngine` → 16 kHz mono → `transcribe.cpp` + выбранная модель на Metal (по умолчанию GigaAM-v4).
- `TextInserter`: Accessibility с проверкой результата, затем clipboard + `⌘V`.
- `CrystalRenderer`: нативные Metal-проходы field / dust / composite.

## Ограничения

- Распознавание офлайн, после отпускания клавиши; стриминга нет.
- Хоткей фиксированный: правый `⌥` и `⌃⌥Space`.
- Одна диктовка — до 5 минут.

## Разработка

```bash
swift build
.build/debug/Ruspher
```

Релиз одной командой: `./scripts/release.sh` — см. [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Лицензии

Код Ruspher — MIT. Модели: GigaAM-v4 © Sber (MIT), Whisper © OpenAI (MIT / Apache 2.0), Parakeet TDT © NVIDIA (CC BY 4.0), Qwen3-ASR © Alibaba (Apache 2.0). transcribe.cpp (MIT), CrystalizedBall © David Haz (MIT + Commons Clause). Текст лицензии компонента: [Resources/ThirdParty/REACT_BITS_LICENSE.md](Resources/ThirdParty/REACT_BITS_LICENSE.md).
