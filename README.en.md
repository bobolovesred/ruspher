<div align="center">

# Ruspher

**Local offline voice dictation for macOS**

Hold a key, speak, release — your text appears right at the cursor.<br>
Runs locally on Apple Silicon via Metal. No cloud, no accounts, no subscriptions.

<p>
  <a href="README.md">Русский</a> · <strong>English</strong>
</p>

<p>
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-Metal-5E4AE3?style=flat-square" alt="Apple Silicon Metal">
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/License-MIT-2DA44E?style=flat-square" alt="MIT License">
</p>

<p>
  <img src="docs/hero.png" width="100%" alt="Ruspher — native Metal orb indicator">
</p>

</div>

---

## Why Ruspher

Built-in macOS dictation struggles with Russian and technical vocabulary, while cloud tools send your voice to remote servers and lock basic features behind subscriptions.

**Ruspher** runs modern ASR models locally through `transcribe.cpp` and Metal — fast, quiet, and private. Audio stays in memory, is transcribed on your Mac, and never leaves the device.

## Demo

**Dictation** (`Right ⌥`):

<p align="center">
  <img src="docs/demo.gif" width="100%" alt="Ruspher dictation demo">
</p>

**Translator mode** (`Right ⌥ + ⇧`, offline `RU → EN` via Apple Translation):

<p align="center">
  <img src="docs/demo-translate.gif" width="100%" alt="Ruspher translator mode demo">
</p>

## Features

- **Works in any app.** Inserts text via the Accessibility API (`AXSelectedText` / `AXValue`) on a background queue with async verification and per-app strategy caching (`bundleID::role`) — fast, jank-free, and duplicate-free in Telegram, Chrome, Electron apps, and standard fields. Falls back cleanly to clipboard + `⌘V` and restores your previous clipboard when AX isn't supported.
- **Smart text cleanup.** Auto-spacing, context-aware casing (protecting capitalized terms from your dictionary), custom replacements (supports `\n` and `\t`), and voice commands (`новая строка`, `новый абзац`).
- **Multiple models.** Switch on the fly from the menu bar or settings without restarting, or add custom `.gguf` / `.bin` models via HTTPS URL or local file import with `GGUF` header verification and optional `SHA-256` checking.
- **Flexible controls.** Hold-to-talk on a configurable modifier key, double-tap hands-free mode with a live timer, global `⌃⌥Space` toggle, and `CGEventTap`-backed `Esc` cancellation (consumes `Esc` without forwarding it to the target app).
- **Translator mode (`Right ⌥ + ⇧` / `⌃⌥T`).** Speak in one language and get the translation pasted right at your cursor (`RU → EN`, `EN → RU`, `DE`, `ES`, `FR`, `ZH`, `JA`). Uses on-device **Apple Translation** (macOS 26+, zero extra app size, automatic retry on cold-start glitches) or any **Ollama / OpenAI-compatible** endpoint (`TranslateGemma`, `Gemma 4`, `Hy-MT2`, OpenRouter; API key stored locally in a private `0600` file). History keeps both the translation and the original text.
- **Quick history & repeat paste.** Searchable local history, a Spotlight-style quick picker (`⌃⌥H`), instant repeat-paste of the last dictation (`⌃⌥V`), usage stats, quiet update checks, and a bilingual UI (`English` / `Русский`, switchable live in settings).
- **Comfortable recording.** Optional system audio ducking (respects manual volume changes), microphone picker, and a silent-mic warning.
- **Native Metal orb.** A compact voice-reactive sphere near the text caret whose accent color adapts to the active model — no WebKit or JavaScript.

## Supported Models

| Model | Languages & notes | Quantization | Size |
| :--- | :--- | :---: | :---: |
| **GigaAM-v4** *(default)* | Russian with punctuation & casing · Sber | `Q8_0` | 243 MB |
| **TinyASR RU · EN · UK** | RU + EN + UK, automatic language ID, punctuation · Telegram | `INT4` | 40 MB |
| **Parakeet TDT v3** | RU, EN + 25 languages, very fast · NVIDIA | `Q8_0` | 705 MB |
| **Whisper Large v3 Turbo** | 99 languages, high accuracy · OpenAI | `Q5_K_M` | 591 MB |
| **Whisper Small** | 99 languages, compact · OpenAI | `Q8_0` | 257 MB |
| **Qwen3-ASR 0.6B** | Multilingual · Alibaba | `Q8_0` | 811 MB |

Custom `.gguf` and `.bin` models can be added in **Settings → Models**. All model files live locally in `~/Library/Application Support/Ruspher/models`.

## Installation

**Requirements:** macOS 14+, Apple Silicon, Xcode Command Line Tools.

### Download a release

Grab the latest `.dmg` from [Releases](https://github.com/bobolovesred/ruspher/releases/latest), drag **Ruspher** to **Applications**, and on first launch right-click → **Open** (builds are not Apple-notarized yet).

### Build from source

```bash
git clone https://github.com/bobolovesred/ruspher.git
cd ruspher
./build_app.sh --install
open -a Ruspher
```

Run `./build_app.sh` without `--install` to build only into `dist/Ruspher.app`.

On first launch, grant **Microphone** and **Accessibility** permissions (required for the global hotkey and text insertion) and download the default model.

## Controls

| Action | Shortcut |
| :--- | :--- |
| Hold-to-talk | Hold trigger key *(default: Right `⌥`)* |
| Dictate with translation | Right `⌥ + ⇧` *(in either order, or add `⇧` mid-recording)* |
| Hands-free mode | Double-tap trigger key *(tap once more to stop)* |
| Toggle recording | `⌃⌥Space` |
| Toggle translation | `⌃⌥T` |
| Paste last dictation | `⌃⌥V` |
| Quick history HUD | `⌃⌥H` |
| LLM command mode | `⌥/` |
| Scratchpad | `⌃⌥N` |
| Cancel recording | `Esc` |

The trigger key can be changed in **Settings → General**: Right/Left `⌥`, Right `⌘`, `Fn`, Right `⇧`, or Left `⌃`.

## Architecture

```text
AVAudioEngine (selected mic, hardware rate)
  └─▶ resample to 16 kHz mono
        └─▶ transcribe.cpp (Metal)
              └─▶ replacements + voice commands
                    └─▶ TextInserter (per-app cache → AX + async verify → clipboard fallback)
```

- **`OverlayPanel` / `CrystalRenderer`** — transparent `NSPanel` anchored to the caret with a 3-pass Metal shader (`field` → `dust` → `composite`).
- **`HotkeyMonitor` / `GlobalHotkey`** — global modifier monitor (hold + double-tap hands-free), `CGEventTap` `Esc` cancel (with `NSEvent` fallback), and Carbon global hotkeys (`⌃⌥Space`, `⌃⌥V`, `⌃⌥H`, `⌃⌥T`).
- **`TranslatorService`** — offline Apple Translation (macOS 26+, transient retry) or OpenAI-compatible endpoint (Ollama / LM Studio / OpenRouter / `llama-server`).
- **`KeychainStore` / `FileSecretStore`** — stores the translator API key in a private `0600` file in Application Support with automatic migration from macOS Keychain and `UserDefaults`.
- **`QuickHistoryPanel`** — lightweight floating picker for the last 12 dictations (`↑`/`↓`, `⏎` to insert, `⌘C` to copy, `Esc` to close).
- **`AudioDucker`** — background CoreAudio volume ducking during dictation with safe restore on exit.
- **`ModelCoordinator` / `ModelManager`** — model lifecycle, downloading, `GGUF` / `SHA-256` verification, and local import.

## Limitations

- Transcription runs after you stop speaking — no live streaming partial tokens yet.
- Single dictation is capped at 5 minutes.
- Builds are ad-hoc / locally signed (not Apple-notarized).

## Development

```bash
swift build
swift test
.build/debug/Ruspher
```

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for CLI flags (`--ax-dump`, `--snapshot`, `--preview`), logging (`~/Library/Logs/Ruspher.log`), and one-command releases (`./scripts/release.sh`).

## License

**Ruspher** is licensed under the [MIT License](LICENSE). The bundled **TinyASR** engine is licensed under GPL-3.0 — keep GPL-3.0 compliance in mind when distributing builds that include it.

Third-party components and models:
- [transcribe.cpp](https://github.com/Beingpax/Transcribe-cpp-swift) (`TranscribeCpp`) — MIT
- [TinyASR](https://github.com/dkaraush/tinyasr) and the `en-ru-uk` model © Telegram Messenger — GPL-3.0 ([license](Resources/ThirdParty/TINYASR_LICENSE.md))
- **GigaAM-v4** © Sber — MIT
- **Parakeet TDT v3** © NVIDIA — CC BY 4.0
- **Whisper** © OpenAI — MIT / Apache 2.0
- **Qwen3-ASR** © Alibaba — Apache 2.0
- **CrystalizedBall** © David Haz — MIT + Commons Clause ([license text](Resources/ThirdParty/REACT_BITS_LICENSE.md))
