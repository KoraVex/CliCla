# Сборка, тестирование и релиз

## Локальная разработка и тесты
```bash
# Проверка синтаксиса всех shell-скриптов
bash -n update.sh scripts/build-app.sh scripts/build-dmg.sh scripts/sign-and-notarize.sh

# Запуск unit и контрактных тестов (работают только в /tmp, не трогают живые данные)
swift test

# CLI-прогон аудита (read-only)
swift run clicla scan
swift run clicla payload-preview
```

## Сборка и установка на свой Mac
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
