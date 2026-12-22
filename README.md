# CliCla

[![CI](https://github.com/KoraVex/CliCla/actions/workflows/ci.yml/badge.svg)](https://github.com/KoraVex/CliCla/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/KoraVex/CliCla)](https://github.com/KoraVex/CliCla/releases/latest)

Нативный AI-аудитор и безопасный очиститель диска для macOS (Swift 6 + SwiftUI, 0 внешних зависимостей). Ищет dev/AI-кэши, локальные LLM-модели, сборочные папки проектов, дубликаты, крупные файлы и остатки удалённых программ.

## Ключевые возможности
- **Метрики APFS и параллельный обход.** Занятое место, доступный объём и оценка очищаемого пространства (`getattrlistbulk` + дедупликация хардлинков + параллельный обход с отменой).
- **45+ встроенных правил:** кэши браузеров (Chrome, Arc, Brave, Firefox, Edge), Xcode/DerivedData/Previews, npm/pnpm/yarn/bun/uv/pip/Cargo/Maven/Gradle/Flutter/Composer/NuGet, системные логи и DiagnosticReports.
- **Карта папок:** три уровня вложенности на одной карте, переход внутрь, доли в `%` и сбор объектов из разных папок для переноса в Корзину.
- **Похожие файлы:** пережатые копии снимков, серии кадров и версии текста. Сравнение по участкам и по распознанному тексту выполняется на Mac.
- **Крупные и старые файлы + Дубликаты (SHA-256):** 100% локальный поиск с фильтрами размера/возраста/типа, Quick Look, пакетным удалением в Корзину и 3-ступенчатым поиском побайтовых копий. Расширенный режим проверяет домашнюю папку, включая кэши и зависимости, и работает только для просмотра.
- **Сборочные артефакты проектов и локальные AI-модели:** поиск `node_modules`, `target`, `.venv`, `.build`, `Pods`, `.next`, `.turbo` с проверкой открытых процессов, а также поштучное управление моделями Ollama (`ollama rm`), LM Studio и HuggingFace.
- **Безопасность выше AI:** `SafetyGuard` (`realpath()` стоп-лист, `O_NOFOLLOW`, защита dirty `.git` и открытых FD через `proc_pidinfo`) + потолок риска для AI ≤ Группа B + байт-в-байт `Payload Inspector`.
- **Умный деинсталлятор, автозагрузка и фоновый страж:** поиск хвостов по `CFBundleIdentifier` с мягким закрытием приложений, `launchctl bootout` для `LaunchAgents`, `statfs`-мониторинг без FSEvents-шторма и встроенный атомарный обновляльщик с проверкой SHA-256 + Ed25519.
- Интерфейс на русском и английском языках и CLI (`clicla`). Часть системных сообщений и правил остаётся на русском.

## Первая проверка

Запустите сканирование и проверьте сводку перед подтверждением очистки. Прямое удаление обходит Корзину, а перемещение в Корзину само по себе не освобождает весь указанный объём.

В журнале показано изменение свободного места во время каждой операции. В него могут попасть фоновые записи других программ. Экспорт плана в формате bash только печатает действия.

Чтобы узнать назначение файла или папки, нажмите «Объяснить с ИИ» в обзоре. На совместимом Mac используется локальная модель Apple. Для TXT, Markdown и PDF до 8 МиБ можно отдельно разрешить чтение первых 1 200 символов.

Для [анализа нераспознанных папок](docs/features/ai-triage.md) выберите сервис в «Настройки → Анализ ИИ». Проверка связи использует вымышленный пример. Перед анализом нажмите «Что увидит ИИ».

## Установка

### Через Homebrew Cask
```bash
brew install --cask KoraVex/tap/clicla
```

### Установка из GitHub с проверкой SHA-256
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
