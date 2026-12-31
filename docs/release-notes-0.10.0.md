# Ruspher {{VERSION}}

Локальная офлайн-диктовка для macOS / Local offline voice dictation for macOS.

## Что в релизе (RU)

Крупное обновление надёжности и внутренней архитектуры.

- **Стабильность диктовки:** исправлены гонки отмены и устаревших колбэков записи, распознавания, перевода, команд и вставки; отмена работает на всех этапах; лимиты длины учитываются для живых записей и файлов.
- **Безопасная миграция настроек:** все параметры переносятся в единый формат с резервными копиями при повреждении; ключ переводчика продолжает храниться локально (0600) и больше не возвращается после очистки.
- **Безопасность:** закрыт path traversal при добавлении моделей, проверяются HTTPS-редиректы, API-ключ не отправляется на удалённые HTTP-адреса, тело HTTP-ошибок не пишется в лог.
- **Вставка текста:** устранены двойные вставки, порча буфера при быстрых повторных вставках и вставка не в то приложение; корректная работа Secure Input и форматирования.
- **Длинные файлы:** транскрипция аудиофайлов теперь потоковая — многочасовые записи не загружаются целиком в память.
- **Модели:** импорт не перезаписывает встроенные модели, переиспользуются уже скачанные файлы, запрещено удаление активной модели во время диктовки.
- **Удобство и UI:** исправлены хоткеи (смена клавиши, двойной тап, Esc), меню, окна онбординга/настроек, Quick History и Scratchpad, поиск и статистика, доступность и контрастность, локализация CLI.
- **Переводчик, обновления, автозапуск:** отмена и таймауты Apple Translation, ретраи OpenAI-совместимого API, корректная проверка обновлений и статуса автозапуска.

Примечание: при первом запуске настройки автоматически мигрируют из старого формата. Откат на 0.9.0 после миграции не увидит новые настройки.

## What's New (EN)

A major reliability and internal architecture update.

- **Dictation reliability:** fixed races and stale callbacks across recording, ASR, translation, command, polish and insertion; cancellation now works at every stage; duration limits apply to both live recordings and files.
- **Safe settings migration:** all preferences now live in a single versioned format with corrupt-data backups; the translator API key stays local (0600) and no longer reappears after being cleared.
- **Security:** closed a model path-traversal issue, validate HTTPS redirects, never send API keys to remote HTTP endpoints, and keep HTTP error bodies out of logs.
- **Text insertion:** fixed double insertions, clipboard corruption during rapid consecutive insertions and insertions into the wrong app; Secure Input and formatting are handled correctly.
- **Long files:** audio file transcription is now streaming — multi-hour recordings are no longer loaded into memory at once.
- **Models:** local imports never overwrite built-in models, already-downloaded bundle files are reused, and the active model cannot be deleted during dictation.
- **UX & UI:** fixed hotkeys (trigger key change, double-tap, Esc), menus, onboarding/settings windows, Quick History and Scratchpad, history search and statistics, accessibility and contrast, and CLI localization.
- **Translator, updates, launch at login:** Apple Translation cancellation and timeouts, OpenAI-compatible retries, correct update checks and login-item status handling.

Note: settings are migrated automatically on first launch. Downgrading to 0.9.0 after migration will not see the new settings.

## Установка / Installation

1. Скачайте `{{DMG}}` и откройте его / Download and open `{{DMG}}`.
2. Перетащите **Ruspher** в **Applications** / Drag **Ruspher** to **Applications**.
3. Первый запуск: правый клик по приложению → **Open** (сборка не нотаризована Apple) / On first launch, right-click → **Open** (not Apple-notarized).
4. Разрешите микрофон и Accessibility / Grant Microphone and Accessibility permissions.
5. Зажмите правый `⌥` и говорите / Hold Right `⌥` and speak.

Требования / Requirements: macOS 14+, Apple Silicon.

SHA-256: `{{SHA256}}`
