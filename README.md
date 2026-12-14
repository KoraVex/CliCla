# CliCla

[![CI](https://github.com/KoraVex/CliCla/actions/workflows/ci.yml/badge.svg)](https://github.com/KoraVex/CliCla/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/KoraVex/CliCla)](https://github.com/KoraVex/CliCla/releases/latest)

Нативный AI-аудитор и безопасный очиститель диска для macOS (Swift 6 + SwiftUI, 0 внешних зависимостей). Находит десятки гигабайт dev/AI-кэшей, локальных LLM-моделей, сборочных папок проектов, дубликатов, крупных файлов и хвостов удалённых программ.

## Ключевые возможности
- **3 честные метрики APFS и параллельный движок:** Физически занято, Снимки/Purgeable и Реально освободится (`getattrlistbulk` + дедупликация хардлинков + параллельный обход с отменой).
- **45+ встроенных правил:** кэши браузеров (Chrome, Arc, Brave, Firefox, Edge), Xcode/DerivedData/Previews, npm/pnpm/yarn/bun/uv/pip/Cargo/Maven/Gradle/Flutter/Composer/NuGet, системные логи и DiagnosticReports.
- **Space Lens:** интерактивная drill-down карта папок с хлебными крошками и долями в `%`.
- **Крупные и старые файлы + Дубликаты (SHA-256):** 100% локальный поиск с фильтрами размера/возраста/типа, Quick Look, пакетным удалением в Корзину и 3-ступенчатым поиском побайтовых копий.
- **Сборочные артефакты проектов и локальные AI-модели:** поиск `node_modules`, `target`, `.venv`, `.build`, `Pods`, `.next`, `.turbo` с проверкой открытых процессов, а также поштучное управление моделями Ollama (`ollama rm`), LM Studio и HuggingFace.
- **Безопасность выше AI:** `SafetyGuard` (`realpath()` стоп-лист, `O_NOFOLLOW`, защита dirty `.git` и открытых FD через `proc_pidinfo`) + потолок риска для AI ≤ Группа B + байт-в-байт `Payload Inspector`.
- **Умный деинсталлятор, автозагрузка и фоновый страж:** поиск хвостов по `CFBundleIdentifier` с мягким закрытием приложений, `launchctl bootout` для `LaunchAgents`, `statfs`-мониторинг без FSEvents-шторма и встроенный атомарный обновляльщик с проверкой SHA-256 + Ed25519.
- **100% RU/EN локализация** и полноценный **CLI (`clicla`)**.

## Установка

### Через Homebrew Cask
```bash
brew install --cask KoraVex/tap/clicla
```

### Одна команда (проверенный релиз с GitHub)
```bash
curl -fsSL https://github.com/KoraVex/CliCla/releases/latest/download/install-app.sh | bash
```

### Из исходников
```bash
# Прогнать тесты
swift test

# Собрать и установить / обновить /Applications/CliCla.app
./update.sh --no-pull

# CLI-команды (read-only по умолчанию)
swift run clicla scan
swift run clicla large 100
swift run clicla duplicates
swift run clicla projects
swift run clicla models
swift run clicla doctor
```

## Навигация по документации
- Для AI-агентов: [CLAUDE.md](CLAUDE.md) и [AGENTS.md](AGENTS.md)
- Текущий статус и открытые риски: [docs/STATUS.md](docs/STATUS.md)
- Архитектура и инварианты: [docs/architecture/pipeline-and-safety.md](docs/architecture/pipeline-and-safety.md)
- Обновляльщик: [docs/features/updater.md](docs/features/updater.md)
- Сборка, тесты и нотаризация: [docs/development/build-and-release.md](docs/development/build-and-release.md)
- История изменений: [CHANGELOG.md](CHANGELOG.md)
