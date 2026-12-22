# Сборка, тестирование и релиз

## Локальная разработка и тесты
```bash
# Проверка синтаксиса всех shell-скриптов
bash -n update.sh scripts/build-app.sh scripts/build-dmg.sh scripts/sign-and-notarize.sh scripts/install-app.sh scripts/generate-release-signing-key.sh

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

## Прямая дистрибуция (Developer ID + Notarization)
CliCla распространяется напрямую через DMG вне Mac App Store для легитимного доступа к диску (Full Disk Access) без ограничений App Sandbox.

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
- `.github/workflows/release.yml` — при теге `v*` проверяет наличие `## [X.Y.Z]` в `CHANGELOG.md`, собирает `CliCla.zip`, `.sha256`, подписывает `.sig` (при наличии `RELEASE_SIGNING_PRIVATE_KEY`) и публикует релиз вместе с однокомандным установщиком `scripts/install-app.sh`.
- Homebrew Cask tap: `KoraVex/homebrew-tap` (`brew install --cask KoraVex/tap/clicla`).
