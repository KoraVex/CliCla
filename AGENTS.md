# AGENTS.md — CliCla Operational Guide

Главный регламент для AI-агентов. Обзор продукта — в [README.md](README.md), активный статус — в [docs/STATUS.md](docs/STATUS.md).

## 1. Карта документации (один владелец на каждый вид знания)
- `README.md` — обзор продукта, быстрый старт, навигация.
- `docs/STATUS.md` — только активная работа, открытые риски, ручные проверки и следующий шаг (закрытое удалять).
- `docs/architecture/pipeline-and-safety.md` — 6-слойный пайплайн, APFS-метрики, TCC/FDA, инварианты безопасности.
- `docs/features/updater.md` — `update.sh`, `LocalRepoUpdater`, `GitHubReleaseUpdater`, хэширование `app.sha256`.
- `docs/development/build-and-release.md` — сборка, `swift test`, DMG, Developer ID и нотаризация.
- `docs/development/website.md` — сайт: сборка, тексты, связь с кодом программы.
- `CHANGELOG.md` — пользовательская история релизов (`## [X.Y.Z]`).

## 2. Жёсткие инварианты (нарушать запрещено)
1. **Детерминизм выше AI (LLM Risk Cap):** любой вердикт с `source == .aiEstimate` ограничен уровнем **Risk B** (`review`) и никогда не отмечается автоматически (`isSelected = false`).
2. **Нулевая утечка PII в облачный AI:** `PrivacySanitizer` обязан блокировать `~/Documents`, `~/Desktop`, `~/Downloads`, `~/Pictures`, `~/Movies`, `~/Music`, `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, `~/Library/Keychains`, `~/Library/Mail`, `~/Library/Messages`. `Payload Inspector` показывает ровно тот UTF-8 JSON-буфер (`exactJSONString`), который уходит в AI.
3. **Защита от симлинков и TOCTOU:** `SafetyGuard.isPathSafeToMutate()` проверяет `realpath()` непосредственно перед любой мутацией; `DirectUnlink` обходит директории строго с `O_NOFOLLOW`, снимает `chflags nouchg` и добавляет `u+w` без перехода по симлинкам.
4. **Защита живой работы:** папки с dirty/unpushed `.git` принудительно переводятся в Risk C (`personal`). Единственное исключение (решение владельца): игнорируемая Git папка сборки, где 60 дней не менялись ни она, ни проект, при чистой рабочей копии доступна для Корзины и без отправленных коммитов; папки с открытыми файловыми дескрипторами (`proc_pidinfo` для `getuid()`) понижаются с Risk A до Risk B.
5. **Нативный карантин и адаптеры:** вместо самописной папки карантина используется `FileManager.trashItem`; для `brew`, `xcrun simctl`, `tmutil`, `docker` используются нативные команды, для `LaunchAgents` — `launchctl bootout gui/<uid>/<label>`.
6. **Без FSEvents-шторма:** `DiskMonitor` использует только периодический `statfs`-поллинг и запускает дифф-скан по SQLite только при просадке свободного места.
7. **Единый источник версии и безопасная подпись:** `VERSION` в корне обязан совпадать с `CliClaVersion.current`; `scripts/build-app.sh` выполняет `strip -x` и `xattr -cr` строго до `codesign`, не мутируя бандл после подписи; изменяемые настройки хранятся в `UserDefaults`, никогда в `Info.plist`.
8. **Без персональных путей и секретов в git:** в коде, тестах и документации запрещены реальные API-ключи и личные пути разработчика.

## 3. Обязательные команды проверки перед коммитом
```bash
bash -n update.sh scripts/build-app.sh scripts/build-dmg.sh scripts/sign-and-notarize.sh scripts/install-app.sh scripts/generate-release-signing-key.sh scripts/test-install.sh
swift test
swift build -c release --product CliClaApp
./update.sh --check --no-pull
node website/build.mjs --check
```

## 4. Подводные камни окружения
- Swift 6 strict concurrency включён по умолчанию: все модели в `CliClaCore` обязаны быть `Sendable`, C-дескрипторы внутри `actor` (например, `sqlite3`) помечаются `nonisolated(unsafe)` для `deinit`.
- `@Observable` не поддерживает `lazy var` — зависимости инициализируются в `init()`.
- `UNUserNotificationCenter` и `SMAppService.mainApp` вызывать только при `Bundle.main.bundleIdentifier != nil`, иначе запуск через `swift run` упадёт.
- `scripts/build-app.sh` и `update.sh` используют `LC_ALL=C sort -z` и `find ... -print0 | xargs -0` для детерминированного `app.sha256`.
