# CliCla — Текущий статус (Prospective)

## Точка входа для новой сессии
- Текущая версия в `VERSION` и `/Applications/CliCla.app`: **1.5.0** (установлена атомарно, хэш `app.sha256` синхронизирован).
- Перед началом любой задачи в новой сессии прочитать `AGENTS.md` и выполнить `./update.sh --check --no-pull` + `swift test`.

## Активный фокус
- Публикация репозитория на GitHub (`origin`), генерация релизного ключа Ed25519 и выпуск первого тега `v1.5.0`.
- Полноценный прогон AI-триажа «серой зоны» на реальном API-ключе (OpenRouter/OpenAI/Gemini) и локальном Ollama endpoint.

## Открытые риски и ограничения
- **APFS-клоны (`cp -c`, `pnpm`, слои VM):** `getattrlistbulk` (`ATTR_FILE_ALLOCSIZE`) дедуплицирует хардлинки (`ATTR_CMN_FILEID`) и sparse-файлы, но без пофайлового `F_LOG2PHYS_EXT` не различает APFS-клоны — оценки помечаются `~`.
- **Root-уровень (`/Library/LaunchDaemons`, системные `.pkg`-хвосты):** v1.x работает в user-space + Full Disk Access; привилегированный XPC helper (`SMAppService`) отложен до отдельной спеки.
- **Ed25519-ключ релизов:** `GitHubReleaseUpdater.trustedPublicKeysBase64` пуст до запуска `./scripts/generate-release-signing-key.sh` и добавления `RELEASE_SIGNING_PRIVATE_KEY` в секреты GitHub.

## Незакрытые ручные проверки
- [ ] Выдать `/Applications/CliCla.app` **Full Disk Access** в Системных настройках macOS и убедиться, что баннер FDA исчез.
- [ ] Проверить AI-триаж «серой зоны» в GUI с реальным BYOK-ключом или локальным Ollama endpoint.
- [ ] Проверить доставку системного уведомления `NativeNotifier` из `/Applications/CliCla.app`.
- [ ] Прогнать `./scripts/sign-and-notarize.sh` с сертификатом Developer ID Application.

## Следующие шаги
1. Привязать GitHub `origin`, сгенерировать Ed25519-ключ и выпустить `v1.5.0` через `.github/workflows/release.yml`.
2. При необходимости расширить RU/EN локализацию на внутренние подписи `UninstallerView`, `LaunchAgentsView`, `MonitorView` и `UpdateSheetView`.
