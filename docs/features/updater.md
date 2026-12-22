# Обновляльщик и версионирование CliCla

## Единый источник версии
- Корневой файл `VERSION` задаёт `CFBundleShortVersionString` и `CFBundleVersion` при сборке в `scripts/build-app.sh`.
- Константа `CliClaVersion.current` в `Sources/CliClaCore/Updater/AppVersion.swift` обязана совпадать с `VERSION` (проверяется контрактным тестом в `CliClaCoreTests`).

## Канонический хэш `app.sha256`
`scripts/build-app.sh` и `update.sh` вычисляют идентичный SHA-256 по `VERSION`, `Package.swift`, `scripts/build-app.sh`, `scripts/generate-icon.swift` и всем файлам в `Sources/` (через `LC_ALL=C sort -z` и `find ... -print0 | xargs -0`) и сохраняют его в `CliCla.app/Contents/Resources/app.sha256`.

## Два канала обновления

### 1. Локальный репозиторий (`update.sh` + `LocalRepoUpdater`)
- Запуск из терминала: `./update.sh` (флаги: `--check`, `--no-pull`, `--force`, `--relaunch`).
- После получения исходников локальное обновление сравнивает три числовые части версии. Если установлена более новая версия, замена блокируется даже с `--force`. При равных версиях можно установить локальные изменения по хешу.
- Запуск из GUI: `LocalRepoUpdater` вызывает `update.sh --from-app-pid <PID>` с потоковым чтением stdout/stderr.
- Атомарная установка: сборка в `/tmp/clicla-update.XXXXXX/CliCla.app` → копирование в `/Applications/.CliCla.app.new.$$` → перемещение старого бандла в `.CliCla.app.old.$$` → атомарный `mv` в `/Applications/CliCla.app` с откатом через `trap` при любой ошибке.
- При `--from-app-pid` запускается отвязанный `nohup`-скрипт (лог `~/Library/Logs/CliCla/update-relaunch.log`), который ждёт корректного выхода процесса, выполняет атомарную подмену и открывает обновлённый `/Applications/CliCla.app`.

### 2. GitHub Releases (`GitHubReleaseUpdater`)
- Сравнивает последний релиз строго с **версией на диске** (`/Applications/CliCla.app/Contents/Info.plist`), а не только с версией в памяти запущенного процесса.
- Если бандл на диске уже новее запущенного процесса, возвращает `.restartRequired` вместо предложения отката.
- `downloadAndInstall()` скачивает `.zip`-ассет, требует `.zip.sha256`, подпись Ed25519 `.zip.sig` и доверенный ключ, проверяет контрольную сумму и подпись (`CryptoKit`), распаковывает через `ditto -x -k`, атомарно подменяет `/Applications/CliCla.app` и перезапускает через `nohup` (лог `~/Library/Logs/CliCla/github-update-relaunch.log`).
- Генерация ключевой пары Ed25519: `./scripts/generate-release-signing-key.sh` (приватный ключ → GitHub Secret `RELEASE_SIGNING_PRIVATE_KEY`, публичный → `GitHubReleaseUpdater.trustedPublicKeysBase64`).

При отсутствии любого из этих компонентов встроенный обновляльщик останавливается до распаковки. Отдельный скрипт `scripts/install-app.sh` требует SHA-256 и сверяет его с загруженным архивом. Он не проверяет Ed25519.

## Стабильная подпись локальных сборок

Для первичной привязки используйте `./update.sh --development-signing --no-pull --relaunch` при наличии одной действительной Apple Development identity. Повторный запуск локального обновления, в том числе из GUI, извлекает отпечаток сертификата установленной копии и сверяет с доступными удостоверениями. Для новой сборки проверяются тот же сертификат и прежнее требование macOS к подписи. При недоступном сертификате обновление останавливается до замены. Истечение срока действия требует отдельного перехода на новый сертификат.

Подпись разработки предназначена для локального Mac. Сборка ZIP не получает этот ключ. Встроенный установщик GitHub для подписанной копии дополнительно проверяет совместимость подписей. Если подпись релиза другая, используйте локальное обновление из репозитория. При первой смене подписи macOS может заново запросить разрешения.
