# Сборка, тестирование и релиз

## Локальная разработка и тесты
```bash
# Проверка синтаксиса всех shell-скриптов
bash -n update.sh scripts/build-app.sh scripts/build-dmg.sh scripts/sign-and-notarize.sh scripts/install-app.sh scripts/generate-release-signing-key.sh scripts/test-install.sh

# Запуск unit и контрактных тестов (работают только в /tmp, не трогают живые данные)
swift test

# CLI-прогон аудита и диагностики (read-only)
swift run clicla doctor
swift run clicla scan
swift run clicla large 100
swift run clicla duplicates
swift run clicla projects
swift run clicla models
swift run clicla vms
swift run clicla agents
swift run clicla payload-preview
```

## Сборка и установка на свой Mac

Единственный установленный экземпляр находится в `/Applications/CliCla.app`. Для передачи сборки выполните `./scripts/build-app.sh` без аргументов. В `build/` останется ZIP. Для локальных проверок не распаковывайте его в проект. Сценарии установки и упаковки создают временный каталог через `mktemp -d /tmp/clicla-stage.XXXXXX` и удаляют его при выходе. Проверка `bash scripts/test-build-output.sh` запрещает выпуск дополнительных приложений в индексируемой папке проекта.

```bash
# Собрать и атомарно установить/обновить /Applications/CliCla.app (с перезапуском)
./update.sh --no-pull

# Только проверить, нужно ли обновление (JSON)
./update.sh --check --no-pull

# Собрать локальный DMG-установщик
./scripts/build-dmg.sh
```

## Команда внутри приложения
`build-app.sh` кладёт `clicla` в `Contents/Helpers` и подписывает её раньше приложения: иначе строгая проверка подписи не пройдёт. `sign-and-notarize.sh` повторяет это с Developer ID.

## Платформа
Поддерживается только Apple silicon и macOS 14 или новее. `build-app.sh` всегда собирает `arm64`, `install-app.sh` отказывается работать на Intel, каталог Homebrew требует `arch: :arm64`.

## Как распространяется сейчас
Подписки Apple Developer нет, поэтому выпуски подписаны ad hoc и не нотаризованы.
- Загрузка браузером и Homebrew ставят метку карантина: первый запуск разрешают в «Конфиденциальность и безопасность».
- `install-app.sh` скачивает через `curl`, который метку не ставит. Скрипт ничего не снимает и не меняет настройки защиты.
- Подпись ad hoc меняется с каждой сборкой, поэтому после обновления macOS может заново запросить полный доступ к диску.

Проверка установщика: `bash scripts/test-install.sh`. Настоящая установка без замены рабочей копии: `CLICLA_INSTALL_DIR=<временная папка> CLICLA_NO_LAUNCH=1 bash scripts/install-app.sh`.

## Когда появится подписка: Developer ID и нотаризация

1. Разовая настройка учётных данных `notarytool`:
   ```bash
   xcrun notarytool store-credentials "clicla-notary" \
     --apple-id "you@example.com" \
     --team-id "YOUR_TEAM_ID" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```
2. Подпись, нотаризация и прикрепление тикета (`stapler`):
   ```bash
   export DEVELOPER_ID_IDENTITY="Developer ID Application: Your Name (YOUR_TEAM_ID)"
   export NOTARY_KEYCHAIN_PROFILE="clicla-notary"
   ./scripts/sign-and-notarize.sh
   ```

## CI/CD и публикация на GitHub
- `.github/workflows/ci.yml` — проверяет `bash -n`, лимиты `project-docs`, `swift test` и release-сборку на `macos-15`.
- `.github/workflows/release.yml` — при теге `v*` проверяет наличие `## [X.Y.Z]` в `CHANGELOG.md`, собирает ZIP и DMG с `.sha256`, подписывает ZIP `.sig` (при наличии `RELEASE_SIGNING_PRIVATE_KEY`) и публикует релиз с текстом из `CHANGELOG.md` и установщиком `scripts/install-app.sh`.
- Homebrew Cask tap: `KoraVex/homebrew-tap` (`brew install --cask KoraVex/tap/clicla`). После выпуска вручную обновите в нём `version` и `sha256`.
