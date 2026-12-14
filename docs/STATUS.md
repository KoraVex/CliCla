# CliCla — Текущий статус (Prospective)

## Активный фокус
- Подготовка к первой публичной публикации репозитория на GitHub и выпуску первого подписанного релиза через `.github/workflows/release.yml`.

## Открытые риски и ограничения
- **APFS-клоны (`cp -c`, `pnpm`, слои VM):** `getattrlistbulk` (`ATTR_FILE_ALLOCSIZE`) дедуплицирует хардлинки (`ATTR_CMN_FILEID`) и sparse-файлы, но без пофайлового `F_LOG2PHYS_EXT` не различает APFS-клоны — оценки помечаются `~`.
- **Root-уровень (`/Library/LaunchDaemons`, системные `.pkg`-хвосты):** v1.x намеренно работает в user-space + Full Disk Access; привилегированный XPC helper (`SMAppService`) отложен до отдельной спеки.
- **Ed25519-ключ релизов:** `GitHubReleaseUpdater.trustedPublicKeysBase64` пуст до генерации ключа (`./scripts/generate-release-signing-key.sh`) и добавления `RELEASE_SIGNING_PRIVATE_KEY` в секреты GitHub.

## Незакрытые ручные проверки
- [ ] Проверить AI-триаж «серой зоны» в GUI через реальный BYOK-ключ (OpenRouter/OpenAI/Gemini) или локальный Ollama endpoint.
- [ ] Проверить получение системного уведомления `NativeNotifier` из `/Applications/CliCla.app`.
- [ ] Прогнать `./scripts/sign-and-notarize.sh` с реальным сертификатом Developer ID Application.

## Следующий шаг
1. Создать репозиторий на GitHub, добавить `origin`, сгенерировать Ed25519-ключ и выпустить тег `v1.5.0`.
