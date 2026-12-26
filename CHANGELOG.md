# Changelog

## [Unreleased]
- «Похожие файлы»: копии снимков больше не теряют отметку «копия», пока macOS готовит распознавание текста. Раньше «Выбрать все копии» из-за этого пропускала часть файлов.
- «Похожие файлы»: полностью одинаковые файлы тоже показаны и отмечены как копии, включая файлы меньше 1 МБ.
- «Похожие файлы»: новая кнопка «Выбрать все похожие» отмечает всё, кроме первого файла в каждой группе. Подтверждение пишет, сколько среди них не копий.
- «Точные копии»: поиск больше не останавливается на 150 группах и восьмом уровне папок.
- Удаление больше не выглядит зависшим: видны проверка и перенос, пакет можно остановить. Проверка файлов внутри проектов Git ускорена примерно в 15 раз.
- Один изменившийся файл больше не отменяет перенос остальных.

## [1.16.2] - 2026-12-22
- Удаление программ: находятся приложения во вложенных папках (Adobe, Setapp, Utilities), данные расширений, скрипты, общие контейнеры и системные службы. То, что требует пароля администратора, показано отдельно с подсказкой.
- Удаление программ: если CliCla не может удалить программу сама, карточка объясняет причину и что сделать.
- Карта папок открывает папки на внешних дисках. Раньше она писала, что крупного там нет.
- «Остатки» больше не принимают за удалённые программы из вложенных папок.
- Журнал: в разделе «Можно вернуть» лежит всё, что CliCla перенесла в Корзину, в том числе до перезапуска. Более ранние записи туда не попадут.
- Корзину можно очистить в приложении. Сначала показаны размер и самые крупные объекты. Репозитории Git остаются.
- «Обзор» сначала показывает то, что можно удалить безопасно, а объём на проверку пишет отдельно. Кнопки названы «Проверить весь диск» и «Проверить только кэши».
- Тёмная тема: видны рамки, флажки и переключатели.
- Размер текста: обычный, крупный и самый крупный в настройках. Самый мелкий шрифт увеличен.
- Команда `clicla` входит в приложение и говорит по-русски и по-английски.
- Анализ ИИ: обновлены модели по умолчанию. Прежние отключены или скоро отключатся, они заменяются сами, а выбранные вручную сохраняются.
- Модели Ollama: удаляется именно выбранная модель. Раньше одноимённые модели разных авторов не различались.
- Автозапуск: программа без полного пути или на отключённом диске больше не считается удалённой. Незагруженный агент можно убрать.
- Защита: закрыты корни iCloud Drive, облачных дисков, контейнеров программ, `~/.config` и медиатека «Фото» с названием на любом языке.
- Выбранные вручную презентации Keynote, базы, образы дисков и виртуальные машины UTM, Parallels и VMware переносятся в Корзину. Ключи, пароли и данные программ остаются под защитой, причина отказа названа.
- «Дубликаты» учитывают клоны APFS: показано место, которое действительно освободится, а копии с общим местом отмечены.
- Монитор называет папку, которая выросла, а не общую «Библиотеку», и замечает медленную потерю места за сутки. Удалённые папки больше не остаются в снимке.
- Docker: вместо размера всего образа показано, что освободится только его неиспользуемая часть. `Docker.raw` нельзя перенести в Корзину: внутри все контейнеры и тома.
- Поиск программ, крупных файлов, дубликатов, проектов, моделей и виртуальных машин можно отменить. Прежние результаты остаются.
- Файлы, которые есть только в iCloud, при проверке не скачиваются.
- Без инструментов разработчика проверка больше не вызывает окно их установки.
- Команда, не уложившаяся во время, действительно останавливается, и отчёт говорит, что часть данных могла удалиться.
- Обновление: версия внутри архива сверяется с версией релиза. Приложение не заменяется, пока старая копия работает.
- Xcode DerivedData и папки сборки проектов со своими базами снова можно очистить. Загруженные Xcode пакеты остаются.

## [1.16.1] - 2026-12-22
- Установка: команда проверяет процессор, версию macOS и открытую копию до загрузки и объясняет отказ. Mac с Intel не поддерживаются.
- К выпускам добавлен DMG. В описании собраны все способы установки и порядок первого запуска.

## [1.16.0] - 2026-12-22
- Защита: проект считается занятым, если в нём открыт Терминал или запущена программа из его папки, даже без открытых файлов.
- Защита: из кэша JetBrains удаляются только индексы, «Локальная история» остаётся. У Dart и Flutter остаются установленные инструменты. Кэш Spotify перенесён в «На проверку» и защищён, если есть загрузки для работы без сети. Кэш uv тоже требует проверки.
- Защита: кэш за символической ссылкой не предлагается. Части моделей Ollama и Hugging Face распознаются в любой папке и не попадают в крупные файлы и дубликаты.
- Простой проекта считается по всем вложенным файлам. Слишком большой для обхода проект считается активным.
- Добавлены кэши инструментов разработки, Adobe, видеообоев macOS, обновлений iPhone и анализа фото. Файлы сборки находятся ещё в 16 папках и для 11 новых видов: Flutter, Gradle, SvelteKit, Angular и других.
- В «Обзоре» показано, сколько занимают модели Apple Intelligence. CliCla их не удаляет.
- «Похожие файлы» различают прозрачные картинки с белым рисунком: разные значки больше не считаются копиями.
- В «Похожих файлах» среди равных снимков остаётся более ранний, а не его копия «… 2».
- Метка крупного файла «НЕ ОТКРЫВАЛИ» учитывает и открытие, и изменение.
- В английском интерфейсе переведены названия, категории, описания и последствия правил очистки, предупреждения защиты, результаты очистки и сообщения журнала, включая прежние записи.
- Поиск в списке очистки находит объекты по русскому и английскому названию при любом языке интерфейса.
- На английский переведены ход проверки, сообщения обновления, ошибки подключения ИИ, уведомления о месте и пункт службы Finder. При первом запуске язык берётся из системы.
- Сообщения о проверке и ошибках показываются внизу окна и больше не сдвигают кнопки. «Обзор» во время проверки сохраняет две колонки.
- Карта папок не предлагает переносить в Корзину защищённые папки: «Библиотеку», «Рабочий стол», «Документы» и другие.
- Выгруженный прежней версией `rules.json` больше не показывает устаревшие описания кэшей Puppeteer и Playwright и резервных копий iPhone. Свои тексты сохраняются.
- Наведённая строка списка отличается от выбранной. Выбор языка и фильтр AI-моделей приведены к общему стилю.
- Названия стали понятными: разделы «Безопасно», «На проверку», «Личное» и «Не распознано» вместо групп A, B, C и серой зоны, «Анализ ИИ» вместо «AI-триаж». Технические термины в подсказках заменены простыми словами.
- В «Дубликатах», «Похожих файлах», «Крупных файлах», «Файлах проектов» и «На проверку» есть кнопка, которая выбирает всё сразу. В каждой группе копий один файл остаётся.
- При поиске дубликатов по всей домашней папке личные копии можно удалять. Файлы программ показаны отдельно и остаются под защитой.
- Фильтр «Можно вернуть из Корзины» показан только там, где часть объектов удаляется навсегда.
- Панель выбранных файлов находится внизу и не сдвигает список. В защищённых и нераспознанных разделах она поясняет, почему выбирать нечего.
- Журнал не показывает колебания свободного места меньше 1 МБ и понятно отмечает пробный запуск.

## [1.15.0] - 2026-12-22
- Кэши: найдены графические кэши Metal сторонних приложений и вложенные кэши Go независимо от имени программы. Группа A получает их только после 14 дней простоя при закрытом владельце. Браузеры Puppeteer и Playwright перенесены в группу B: сами они заново не скачиваются.
- Карта папок показывает три уровня сразу. Объекты с разных уровней собираются в список и переносятся в Корзину одним подтверждением.
- Похожие файлы проверяются в две ступени: общее сравнение, затем сверка 4096 участков и распознанного на Mac текста. Экраны с разными числами больше не считаются копиями.
- Массовый выбор доступен только для проверенных копий. Похожие кадры и версии текста отмечаются вручную, в каждой группе остаётся хотя бы один файл.
- Подтверждения, окна, индикаторы, панели выбора, фильтры и переключатели приведены к одному стилю. Кнопки названы одинаково, удаление подписано «В Корзину».
- В английском интерфейсе переведены единицы размера и записи журнала. В журнале видно время операции.
- «Серая зона» после быстрой проверки кэшей предлагает полный аудит и больше не сообщает, что папок нет.

## [1.14.0] - 2026-12-22
- Карта папок показывает доли на интерактивных плитках. Полный список и навигация сохранены.
- В «Дубликатах» добавлено локальное сравнение похожих снимков и версий текста в выбранной папке. Результаты доступны только для просмотра.
- Добавлена проверка вложенных кэшей компиляции Go с повторной валидацией перед переносом в Корзину. Выбор по фильтру ограничен видимыми строками.

## [1.13.0] - 2026-12-18
- Появились локальные объяснения назначения файлов и папок из обзора, карты, списка очистки, крупных файлов и службы Finder.
- Убран общий режим «Без удаления». Ручная очистка требует подтверждения. Сохранены отдельная проверка расписания и пробный запуск CLI.
- Добавлена проверка пропущенного запуска после сна. Старые расписания до повторного согласия только сканируют диск.
- Локальное обновление поддерживает постоянную подпись Apple Development и проверяет совместимость при последующих установках.

## [1.12.0] - 2026-12-18
- В деинсталляторе доступна проверка возможных остатков без истории наблюдения. Папки можно показать в Finder.
- Появились дополнительные правила для сетевых кэшей. Каталог установки обновлений Gemini защищён.
- В расписании доступны распознанные кэши скомпилированного кода. Предпросмотр показывает причины пропуска и учитывает активность владельца.
- Повреждённые исключения блокируют очистку. Для правил ручной проверки содержимое повторно проверяется перед действием.

## [1.11.0] - 2026-12-17
- Добавлены отдельные правила сетевого кэша Safari, моделей Apple, журналов и кэшей приложений. При работающем Safari его кэш защищён.
- Проверка по расписанию и наблюдение за остатками выключены по умолчанию. Автоматический перенос в Корзину доступен для выбранных графических кэшей после семи дней простоя при выключенном Dry-Run.
- Служба Finder «Проверить в CliCla» и перетаскивание открывают инспектор приложения или карту папки. Для поиска крупных файлов можно добавлять папки.
- Деинсталлятор показывает защищённые приложения в режиме просмотра. Связанные объекты выбираются отдельно. Исключены совпадения только по имени исполняемого файла, общие контейнеры и данные с несколькими владельцами.

## [1.10.0] - 2026-12-17
- Полная и быстрая проверки используют общие оценки кэшей. В полном режиме старые настройки не отмечают новые правила автоматически.
- Добавлены модули Clang, пакеты Anki и защита вложений Telegram и ожидающих обновлений. Перед очисткой Homebrew повторно проверяется состав плана.
- В обзоре раскрываются локальные причины ошибок. Появилось восстановление доступных объектов последней очистки из Корзины без замены новых файлов.
- Улучшены отмена проверки, интерфейс узкого окна и обработка противоречивых ответов ИИ.

## [1.9.0] - 2026-12-17
- Добавлена отдельная проверка кэшей приложений и разработки без полного обхода диска и ИИ.
- При полном аудите со старой базой новые кэши предлагаются на проверку. Пакеты обновлений защищены.
- Добавлена повторная проверка содержимого перед очисткой группы A. Локальная сборка защищена от отката версии и появления дополнительных копий приложения.

## [1.8.0] - 2026-12-15
### Added
- **Ignore List** (`IgnoreListStore` + Ignore button on every finding + Settings management): shared across GUI and CLI.
- **Keep Only in iCloud** (`FileManager.evictUbiquitousItem`): evicts local downloads for iCloud Drive files in `LargeFilesView` without deleting cloud copies.
- **Virtual Machines Manager** (`VMImagesScanner` + `VMImagesView` + `clicla vms`): discovers Parallels, UTM, VMware Fusion, VirtualBox, Tart, and Docker Desktop images with running-VM protection.
- **Time Machine Snapshots Thinning** (`tmutil thinlocalsnapshots`) and **Trash** quick status/open bar on Dashboard.
- **Scheduled Clean Reminders** (weekly / biweekly / monthly via `NativeNotifier` in Settings; never silently deletes in background).
- **Apple Shortcuts & Spotlight (`AppIntents`)**: `CheckReclaimableSpaceIntent` and `OpenCliClaIntent`.
- **APFS Clone Extent Analyzer** (`APFSExtentAnalyzer` using `fcntl(F_LOG2PHYS_EXT)`) for physical block extent deduplication.
- **Homebrew Cask** distribution via `KoraVex/homebrew-tap` (`brew install --cask KoraVex/tap/clicla`).

## [1.7.0] - 2026-12-15
### Added
- **Space Lens** (`SpaceLensScanner` + `SpaceLensView`): interactive drill-down folder map with breadcrumbs, relative share bars, Reveal in Finder, and Move to Trash.
- **Exact Duplicates Finder** (`DuplicatesScanner` + `DuplicatesView` + `clicla duplicates`): 3-stage local SHA-256 duplicate detection (size → 4 KB head/tail → full SHA-256), auto-suggesting the oldest copy to keep.
- **Local AI Models Manager** (`LocalAIModelsScanner` + `AIModelsView` + `clicla models`): per-model view for Ollama (`ollama rm`), LM Studio, and HuggingFace cache.
- **Quick Look** & batch multi-select in `LargeFilesView`, batch multi-select in `ProjectArtifactsView`, cooperative scan cancellation (`ScanCancellationToken`), and graceful **Quit App** (`NSRunningApplication.terminate()`) in `UninstallerView`.
- Completed 100% RU/EN localization across `PayloadInspectorSheet`, `AuditLogView`, `SettingsView`, and `CleanerViewModel`.

## [1.6.0] - 2026-12-15
### Added
- **Large & Old Files** (`LargeFilesScanner` + `LargeFilesView` + `clicla large`): 100% local POSIX `getattrlistbulk` scanner with size, age, and file-kind filters, skipping `.app`/`.photoslibrary` packages and symlinks.
- **Project Build Artifacts** (`ProjectArtifactsScanner` + `ProjectArtifactsView` + `clicla projects`): detects `node_modules`, Rust `target`, Python `.venv`/`venv`, Swift `.build`, `Pods`, `.next`, and `.turbo` with project inactivity days and open-process detection.
- Expanded `DefaultRules` to 45+ built-in rules (Chrome, Arc, Brave, Firefox, Edge, Spotify, VS Code, Xcode Previews, DiagnosticReports, User Logs, Maven, Flutter/Pub, Composer, NuGet, LM Studio models, iOS Backups).
- 1-click **Clean Safe (Group A)** CTA on Dashboard & Menu Bar, `⌘R` Scan shortcut, and 100% RU/EN localization across all views.

### Performance
- Parallelized `DiskScanner.scanRoots` across top-level entries with lock-protected hardlink deduplication.
- Parallelized independent stages in `CliClaOrchestrator.runScan` (`async let` for APFS metrics, disk scan, open FDs, and installed apps graph).
- Reused `scannedNodes` cache in `RulesEngine.evaluate` to avoid redundant directory re-walks.

## [1.5.0] - 2026-12-15
### Added
- One-click GitHub Release download, SHA-256 + Ed25519 verification, `ditto` extraction, and detached `nohup` atomic self-update in `GitHubReleaseUpdater` and `UpdateSheetView`.
- GitHub Actions CI (`.github/workflows/ci.yml`) and Release (`.github/workflows/release.yml`) workflows, `scripts/generate-release-signing-key.sh`, and one-command `scripts/install-app.sh`.
- CLI commands `clicla agents` and `clicla doctor`, plus RU/EN localization across Overview metrics.

## [1.4.0] - 2026-12-15
### Added
- Native atomic updater `update.sh` (pure bash, `--check` JSON, `app.sha256` hashing, atomic `/Applications` swap with rollback, detached `nohup` relaunch).
- In-app dual updater: `LocalRepoUpdater` (streaming logs) and `GitHubReleaseUpdater` (on-disk version comparison, `restartRequired`, SHA-256 & Ed25519 verification) with `UpdateSheetView`.
- Single source of truth `VERSION` file verified against `CliClaVersion.current`.
- Agent-ready documentation structure (`CLAUDE.md`, `AGENTS.md`, `docs/STATUS.md`, `docs/architecture/`, `docs/features/`, `docs/development/`).

## [1.3.0] - 2026-12-15
### Added
- Runtime RU/EN interface language switcher in Settings.
- Direct Distribution signing & notarization script (`scripts/sign-and-notarize.sh`).
- Product landing page (`website/index.html`).

## [1.2.0] - 2026-12-15
### Added
- `LaunchAgentsManager` and Автозагрузка screen (`launchctl bootout` + Trash).
- Visual segmented Storage Map bar in Overview.
- Native macOS notifications (`NativeNotifier`), Launch at Login (`SMAppService`), `rules.json` export, and DMG packager (`scripts/build-dmg.sh`).

## [1.1.0] - 2026-12-15
### Added
- Lightweight `DiskMonitor` (`statfs`-delta polling without FSEvents storm) + Growth Monitor view.
- Smart `AppUninstaller` (`CFBundleIdentifier` / `Containers` / `LaunchAgents`).
- Expanded dev/AI rules (`uv`, `bun`, `pnpm`, `CoreSimulator`, `JetBrains`, `Ollama`, `Android SDK`, `docker system prune`), search, Reveal in Finder, and native `AppIcon.icns`.

## [1.0.0] - 2026-12-15
### Added
- Initial 6-stage `CliClaCore` engine, `clicla` CLI, and native macOS SwiftUI app.
