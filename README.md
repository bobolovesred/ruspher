# Ruspher

Локальная диктовка для macOS на **GigaAM-v4** от Сбера. Зажал правый `⌥`, сказал, отпустил — текст с пунктуацией и заглавными появился прямо у курсора. Ничего не уходит в сеть.

Похоже на Wispr Flow, только бесплатно, офлайн и с русским «из коробки».

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)
![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-arm64-black)
![Offline](https://img.shields.io/badge/network-offline-success)

<p align="center">
  <img src="docs/orb-recording.png" width="180" alt="Запись">
  <img src="docs/orb-transcribing.png" width="180" alt="Распознавание">
</p>

## Что умеет

- **CrystalizedBall у каретки**: нативный Metal-порт React Bits — стеклянная сфера с электрической кромкой, пылью, вспышками и мягким halo. Без WebKit и JS.
- **Реакция на голос**: вспышки и скорость кромки подхватывают уровень микрофона; при распознавании сфера уходит в холодный синий.
- **Без текста и галочек**: запись — сфера, распознавание — синий вариант, после вставки она плавно исчезает.
- **Тактильный отклик** на старте и остановке (Force Touch trackpad).
- **Свечение**: мягкий halo вокруг сферы, без цветных прямоугольников и обрезки.
- GigaAM-v4 e2e RNN-T: пунктуация, регистр и числа уже в выходе модели.
- Инференс через `transcribe.cpp` (ggml/Metal), GGUF Q8_0, 255 МБ.
- Вставка через Accessibility API, фолбэк на clipboard + `⌘V` с возвратом буфера.
- **История** диктовок с поиском, копированием и удалением.
- **Настройки** с сайдбаром: модель, клавиши, поведение, словарь, история, о приложении.
- **Онбординг** при первом запуске.
- **Автозапуск** при входе.
- Своя иконка и сборка `.dmg`.

## Приватность

- аудио и распознанный текст не отправляются в сеть;
- модель GigaAM скачивается один раз и дальше работает локально;
- лог не содержит текст диктовки;
- история хранится только на Mac: `~/Library/Application Support/Ruspher/history.json`.

## Требования

- macOS 14+
- Apple Silicon (Metal-бэкенд)
- Xcode Command Line Tools: `xcode-select --install`

## Сборка и запуск

```bash
./build_app.sh
open dist/Ruspher.app
```

Собрать `.dmg`:

```bash
./make_dmg.sh
open dist/Ruspher.dmg
```

Для отладки:

```bash
swift build
.build/debug/Ruspher
```

## Первый запуск

1. Приложение попросит **микрофон** — разрешите.
2. Выдайте **Универсальный доступ**: System Settings → Privacy & Security → Accessibility → включите **Ruspher**. Без этого не работают хоткей и вставка.
3. Модель уже скачана в `~/Library/Application Support/Ruspher/models`; если нет — скачайте из онбординга или настроек.

После этого: ставите курсор в любое текстовое поле, зажимаете правый `⌥`, говорите, отпускаете.

> Подпись: приложение подписано стабильным сертификатом **Ruspher Dev**, поэтому пересборки не сбрасывают Accessibility. Если сертификата нет, `build_app.sh` откатывается на ad-hoc, и разрешение придётся выдать заново.
>
> Приложение не нотаризовано Apple: при первом открытии из `.dmg` может понадобиться правый клик → **Open**.

## Клавиши

| Действие | Клавиши |
|---|---|
| Говорить | удерживать правый `⌥` |
| Старт / стоп | `⌃⌥Space` |
| Отмена | `Esc` |
| Меню | иконка-волна в menu bar |

## Проверка движка без UI

```bash
say -v Milena -o /tmp/test.aiff "Привет, это проверка диктовки"
afconvert -f WAVE -d LEI16@16000 -c 1 /tmp/test.aiff /tmp/test.wav
.build/debug/Ruspher --transcribe /tmp/test.wav
```

Параметры модели и лимиты сессии:

```bash
.build/debug/Ruspher --model-info
```

Проверка графики без UI (рендерит один кадр в PNG):

```bash
dist/Ruspher.app/Contents/MacOS/Ruspher --snapshot /tmp/orb.png recording 3 0.35
dist/Ruspher.app/Contents/MacOS/Ruspher --snapshot /tmp/orb-blue.png transcribing 3 0.35
```

Аргументы: путь, режим (`recording` / `transcribing`), секунды симуляции, уровень микрофона 0…1.

## Превью дизайна

```bash
./dist/Ruspher.app/Contents/MacOS/Ruspher --preview recording
./dist/Ruspher.app/Contents/MacOS/Ruspher --preview settings
./dist/Ruspher.app/Contents/MacOS/Ruspher --preview onboarding
```

Доступно: `recording`, `transcribing`, `message`, `settings`, `onboarding`.

## Как это работает

```
правый ⌥ / ⌃⌥Space
        ↓
AVAudioEngine → 16 kHz mono float32
        ↓
transcribe.cpp + GigaAM-v4 (GGUF Q8_0, Metal)
        ↓
Accessibility API / clipboard + ⌘V
        ↓
пилюля у каретки (NSPanel + SwiftUI + Metal)
```

## Графика

Сфера — нативный Metal-рендерер в `Sources/Ruspher/Metal`, без WKWebView, React и JS.

- **field** — аддитивный 2D-шейдер: halo, электрическая кромка из 8 пучков с 4 гармониками, вспышки и дуги.
- **dust** — 4200 point-спрайтов; home/seed генерируются тем же детерминированным RNG, что и в WebGL-версии, дрейф считается в vertex-шейдере.
- **composite** — HDR-таргет `RGBA16F`, soften-тонмаппинг и premultiplied alpha в drawable.

Сцена рисуется в 256×256 (128 pt @2x) и живёт только пока видна пилюля; в покое `MTKView` стоит на паузе. Интерактивный `stir`-проход не портирован, потому что в приложении он был отключён (`interactive: false`). Исходник шейдера — `Resources/Shaders/Crystal.metal`, компилируется Metal при старте.

## Структура

```text
Sources/Ruspher/
  Metal/                    # нативный рендерер сферы: field / dust / composite
  AppDelegate.swift         # жизненный цикл, диктовка, меню, окна
  HotkeyMonitor.swift       # правый ⌥ / Esc
  GlobalHotkey.swift        # ⌃⌥Space
  AudioRecorder.swift       # AVAudioEngine → 16 kHz mono
  TranscriptionEngine.swift # transcribe.cpp + GigaAM-v4
  TextInserter.swift        # Accessibility + clipboard fallback
  CaretLocator.swift        # позиция пилюли у каретки
  ...
Resources/
  Shaders/Crystal.metal     # field + dust + composite
  ThirdParty/               # лицензия CrystalizedBall
build_app.sh                # release .app
make_dmg.sh                 # .dmg
```

## Диагностика

Лог: `~/Library/Logs/Ruspher.log`. Там видно хоткей, длительность записи, число символов и результат вставки. Сам распознанный текст в лог не пишется.

Если Accessibility «залип»:

```bash
tccutil reset Accessibility dev.ruspher.Ruspher
open dist/Ruspher.app
```

Проверка вставки без микрофона (фокус — в текстовое поле):

```bash
dist/Ruspher.app/Contents/MacOS/Ruspher --insert "проверка вставки"
```

Диагностика Accessibility: сфокусируйте поле и выполните

```bash
dist/Ruspher.app/Contents/MacOS/Ruspher --ax-dump
```

Команда печатает роль поля, размеры и флаги `settable`, но не сам текст.

## Ограничения v0.2

- Распознавание офлайн, после отпускания клавиши. Стриминговых партиалов пока нет.
- Хоткей фиксированный (только правый `⌥` + `⌃⌥Space`), без редактора.
- Нет LLM-чистки («э-э», самоисправления) — только словарь замен.
- Одна диктовка ограничена 5 минутами: защита от неограниченного роста PCM-буфера. Сам движок поддерживает long-form.
- Автозапуск может требовать, чтобы приложение лежало в `/Applications`.

## Лицензии

- GigaAM-v4 — © Sber, MIT.
- transcribe.cpp / TranscribeCpp — MIT.
- Код Ruspher — MIT (см. LICENSE).

### Third-party

- **CrystalizedBall** — React Bits, © David Haz, MIT + Commons Clause. В Ruspher используется нативный Metal-порт визуала; полный текст — `Resources/ThirdParty/REACT_BITS_LICENSE.md` (копируется в бандл).

WebKit, React, ReactDOM и ogl в приложении больше не используются.
