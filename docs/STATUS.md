# CliCla — Текущий статус (Prospective)

## Активный фокус
- Стабилизация и проверка на живых машинах двухканального обновляльщика (`update.sh` + `LocalRepoUpdater` + `GitHubReleaseUpdater`).
- Подготовка первой публичной публикации репозитория на GitHub и релиза с подписью Developer ID + Notarization.

## Открытые риски и ограничения
- **APFS-клоны (`cp -c`, `pnpm`, слои VM):** `getattrlistbulk` (`ATTR_FILE_ALLOCSIZE`) корректно дедуплицирует хардлинки (`ATTR_CMN_FILEID`) и sparse-файлы, но без пофайлового `F_LOG2PHYS_EXT` не различает APFS-клоны — оценки помечаются `~`.
- **Root-уровень (`/Library/LaunchDaemons`, системные `.pkg`-хвосты):** v1.x намеренно работает в user-space + Full Disk Access; привилегированный XPC helper (`SMAppService`) отложен до отдельной спеки.
- **Ed25519-ключ релизов:** `GitHubReleaseUpdater.trustedPublicKeysBase64` пуст до настройки публичного GitHub-репозитория и генерации релизной ключевой пары.

## Незакрытые ручные проверки
- [ ] Проверить AI-триаж «серой зоны» в GUI через реальный BYOK-ключ (OpenRouter/OpenAI/Gemini) и локальный Ollama endpoint.
- [ ] Проверить получение системного уведомления `NativeNotifier` из установленного `/Applications/CliCla.app` после предоставления разрешения в macOS.
- [ ] Прогнать `./scripts/sign-and-notarize.sh` с реальным сертификатом Developer ID Application.

## Следующий шаг
1. Привязать GitHub `origin`, задать `githubRepoSlug` по умолчанию и настроить CI workflow (`.github/workflows/ci.yml` + `release.yml`).
