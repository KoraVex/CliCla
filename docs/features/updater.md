# Обновляльщик и версионирование CliCla

## Единый источник версии
- Корневой файл `VERSION` задаёт `CFBundleShortVersionString` и `CFBundleVersion` при сборке в `scripts/build-app.sh`.
- Константа `CliClaVersion.current` в `Sources/CliClaCore/Updater/AppVersion.swift` обязана совпадать с `VERSION` (проверяется контрактным тестом в `CliClaCoreTests`).

## Канонический хэш `app.sha256`
`scripts/build-app.sh` и `update.sh` вычисляют идентичный SHA-256 по `VERSION`, `Package.swift`, `scripts/build-app.sh`, `scripts/generate-icon.swift` и всем файлам в `Sources/` (через `LC_ALL=C sort -z` и `find ... -print0 | xargs -0`) и сохраняют его в `CliCla.app/Contents/Resources/app.sha256`.

## Два канала обновления

### 1. Локальный репозиторий (`update.sh` + `LocalRepoUpdater`)
- Запуск из терминала: `./update.sh` (флаги: `--check`, `--no-pull`, `--force`, `--relaunch`).
- Запуск из GUI: `LocalRepoUpdater` вызывает `update.sh --from-app-pid <PID>` с потоковым чтением stdout/stderr.
- Атомарная установка: сборка в `/tmp/clicla-update.XXXXXX/CliCla.app` → копирование в `/Applications/.CliCla.app.new.$$` → перемещение старого бандла в `.CliCla.app.old.$$` → атомарный `mv` в `/Applications/CliCla.app` с откатом через `trap` при любой ошибке.
- При `--from-app-pid` запускается отвязанный `nohup`-скрипт (лог `~/Library/Logs/CliCla/update-relaunch.log`), который ждёт корректного выхода процесса, выполняет атомарную подмену и открывает обновлённый `/Applications/CliCla.app`.

### 2. GitHub Releases (`GitHubReleaseUpdater`)
- Сравнивает последний релиз строго с **версией на диске** (`/Applications/CliCla.app/Contents/Info.plist`), а не только с версией в памяти запущенного процесса.
- Если бандл на диске уже новее запущенного процесса, возвращает `.restartRequired` вместо предложения отката.
- Поддерживает проверку `.sha256` и опциональной подписи Ed25519 `.sig` через `CryptoKit`.
