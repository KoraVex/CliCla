# CliCla — Текущий статус (Prospective)

## Точка входа для новой сессии
- Текущая версия в `VERSION` и `/Applications/CliCla.app`: **1.8.0** (установлена атомарно, хэш `app.sha256` синхронизирован).
- Перед началом любой задачи в новой сессии прочитать `AGENTS.md` и выполнить `./update.sh --check --no-pull` + `swift test`.

## Активный фокус
- Полноценный прогон AI-триажа «серой зоны» на реальном API-ключе (OpenRouter/OpenAI/Gemini) и локальном Ollama endpoint.
- Ручные GUI-проверки на живом `/Applications/CliCla.app` (FDA, `NativeNotifier`, Developer ID нотаризация).

## Открытые риски и ограничения
- **Root-уровень (`/Library/LaunchDaemons`, системные `.pkg`-хвосты):** v1.x работает в user-space + Full Disk Access; привилегированный XPC helper (`SMAppService.daemon`) отложен до подключения Apple Developer ID.
- **Нотаризация Gatekeeper:** в CI сборка подписывается Ed25519 для встроенного обновляльщика; Apple Developer ID + `notarytool` подключаются после добавления сертификата.

## Незакрытые ручные проверки
- [ ] Выдать `/Applications/CliCla.app` **Full Disk Access** в Системных настройках macOS и убедиться, что баннер FDA исчез.
- [ ] Проверить AI-триаж «серой зоны» в GUI с реальным BYOK-ключом или локальным Ollama endpoint.
- [ ] Проверить доставку системного уведомления `NativeNotifier` из `/Applications/CliCla.app`.
- [ ] Прогнать `./scripts/sign-and-notarize.sh` с сертификатом Developer ID Application.

## Следующие шаги
1. Проверить в GUI ручные чек-листы (FDA, AI-триаж, `NativeNotifier`, `Space Lens`, `Duplicates`, `AI Models`, `VM Manager`, переключение RU/EN).
2. При получении сертификата Apple Developer ID — добавить нотаризацию в `.github/workflows/release.yml` и оценить необходимость привилегированного XPC helper (`SMAppService.daemon`).
