# CliCla

Нативный AI-аудитор и безопасный очиститель диска для macOS (Swift 6 + SwiftUI, 0 внешних зависимостей). Находит десятки гигабайт dev/AI-кэшей, VM-образов и хвостов удалённых программ, которые классические клинеры прячут в «Left Alone».

## Ключевые возможности
- **3 честные метрики APFS:** Физически занято, Снимки/Purgeable и Реально освободится (`getattrlistbulk` + дедупликация хардлинков).
- **Безопасность выше AI:** `SafetyGuard` (`realpath()` стоп-лист, `O_NOFOLLOW`, защита dirty `.git` и открытых процессов) + потолок риска для AI ≤ Группа B.
- **Приватность по умолчанию:** `PrivacySanitizer` блокирует личные папки (`Documents`, `Desktop`, `.ssh`, `.aws`, `Keychains`) и показывает байт-в-байт `Payload Inspector` перед отправкой в BYOK Cloud AI или локальный Ollama/LM Studio.
- **Умный деинсталлятор и автозагрузка:** поиск хвостов по `CFBundleIdentifier` и управление `~/Library/LaunchAgents` через `launchctl bootout`.
- **Фоновый страж без FSEvents-шторма:** `statfs`-поллинг и дифф роста папок по SQLite-снимкам.
- **Встроенный атомарный обновляльщик:** `update.sh` + окно «Обновления» в приложении (локальный репозиторий и GitHub Releases).

## Быстрый старт

```bash
# Прогнать тесты
swift test

# Собрать и установить / обновить /Applications/CliCla.app
./update.sh --no-pull

# Запустить CLI-аудит (read-only)
swift run clicla scan
```

## Навигация по документации
- Для AI-агентов: [CLAUDE.md](CLAUDE.md) и [AGENTS.md](AGENTS.md)
- Текущий статус и открытые риски: [docs/STATUS.md](docs/STATUS.md)
- Архитектура и инварианты: [docs/architecture/pipeline-and-safety.md](docs/architecture/pipeline-and-safety.md)
- Обновляльщик: [docs/features/updater.md](docs/features/updater.md)
- Сборка, тесты и нотаризация: [docs/development/build-and-release.md](docs/development/build-and-release.md)
- История изменений: [CHANGELOG.md](CHANGELOG.md)
