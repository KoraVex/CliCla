# CLAUDE.md

Точка входа для AI-агентов в репозитории **CliCla**.

## Карта документации
- Правила, инварианты и команды проверки: [AGENTS.md](AGENTS.md)
- Текущая работа, риски и ручные проверки: [docs/STATUS.md](docs/STATUS.md)
- Архитектура и границы безопасности: [docs/architecture/pipeline-and-safety.md](docs/architecture/pipeline-and-safety.md)
- Обновляльщик и версионирование: [docs/features/updater.md](docs/features/updater.md)
- Сборка, тесты и нотаризация: [docs/development/build-and-release.md](docs/development/build-and-release.md)

## Критические правила
- **IMPORTANT:** Не ослаблять `SafetyGuard` (`realpath()` стоп-лист, потолок AI ≤ Risk B, защита dirty `.git` и открытых FD).
- **IMPORTANT:** `VERSION` и `CliClaVersion.current` обязаны совпадать; обновляйте оба при смене версии.
- **IMPORTANT:** Тесты и пробники работают только во временных директориях и никогда не меняют живые данные пользователя.
