# Ruspher {{VERSION}}

Локальная офлайн-диктовка для macOS / Local offline voice dictation for macOS.

## Что исправлено (RU)

- Проверка обновлений больше не сообщает «Репозиторий приватный», когда исчерпан анонимный лимит GitHub API (60 запросов в час на IP): лимит теперь распознаётся как временная ошибка с понятным сообщением и не кэшируется на сутки.

## What's Fixed (EN)

- The update checker no longer claims "Repository is private" when GitHub's anonymous API rate limit (60 req/h per IP) is exhausted; the limit is reported as a transient error with a clear message and is not cached for 24 hours.

## Установка / Installation

1. Скачайте `{{DMG}}` и откройте его / Download and open `{{DMG}}`.
2. Перетащите **Ruspher** в **Applications** / Drag **Ruspher** to **Applications**.
3. Первый запуск: правый клик по приложению → **Open** (сборка не нотаризована Apple) / On first launch, right-click → **Open** (not Apple-notarized).
4. Разрешите микрофон и Accessibility / Grant Microphone and Accessibility permissions.
5. Зажмите правый `⌥` и говорите / Hold Right `⌥` and speak.

Требования / Requirements: macOS 14+, Apple Silicon.

SHA-256: `{{SHA256}}`
