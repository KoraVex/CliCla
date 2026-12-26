import Foundation

/// English versions of the texts the core produces in Russian.
/// The Russian text is the key: rules, saved reports, exported `rules.json` and old log entries
/// stay as they are and are translated only when shown. Unknown text is returned unchanged.
public enum EnglishText {
    public static func translate(_ text: String) -> String {
        if let exact = phrases[text] { return exact }
        for template in templates {
            if let result = template.apply(text) { return result }
        }
        return text
    }

    /// `{}` copies the value, `{t}` translates it, `{s}` converts size units.
    /// Values keep their order, so both sides list the same placeholders in the same sequence.
    struct Template: Sendable {
        enum Slot: String, CaseIterable { case raw = "{}", text = "{t}", size = "{s}" }
        let russian: [String]
        let english: [String]
        let slots: [Slot]

        init(_ russian: String, _ english: String) {
            (self.russian, slots) = Self.split(russian)
            let (parts, target) = Self.split(english)
            precondition(target == slots, "Placeholders differ: \(russian)")
            self.english = parts
        }

        private static func split(_ text: String) -> ([String], [Slot]) {
            var parts = [""], slots: [Slot] = [], rest = Substring(text)
            while let first = rest.first {
                if let slot = Slot.allCases.first(where: { rest.hasPrefix($0.rawValue) }) {
                    slots.append(slot)
                    parts.append("")
                    rest = rest.dropFirst(slot.rawValue.count)
                } else {
                    parts[parts.count - 1].append(first)
                    rest = rest.dropFirst()
                }
            }
            return (parts, slots)
        }

        func apply(_ text: String) -> String? {
            guard text.hasPrefix(russian[0]) else { return nil }
            var rest = text.dropFirst(russian[0].count)
            var result = english[0]
            for (index, slot) in slots.enumerated() {
                let next = russian[index + 1]
                let value: Substring
                if index == slots.count - 1 {
                    guard rest.hasSuffix(next) else { return nil }
                    value = rest.dropLast(next.count)
                } else {
                    guard let range = rest.range(of: next) else { return nil }
                    value = rest[..<range.lowerBound]
                    rest = rest[range.upperBound...]
                }
                switch slot {
                case .raw: result += value
                case .text: result += EnglishText.translate(String(value))
                case .size: result += ByteFormat.localized(String(value), english: true)
                }
                result += english[index + 1]
            }
            return result
        }
    }

    static let templates: [Template] = [
        Template("Сетевой кэш {}. Проверьте приложение и доступ к сети.",
                 "{} network cache. Check the app and your network access."),
        // RulesEngine
        Template("Возможный установщик или личный образ (.{}) в папке Загрузки.",
                 "Possible installer or personal disk image (.{}) in Downloads."),
        Template("Битый LaunchAgent: {}", "Broken LaunchAgent: {}"),
        Template("Фоновый агент ссылается на отсутствующий файл: {}.", "The background agent points to a missing file: {}."),
        // SystemMetricsCollector
        Template("Локальные снимки Time Machine ({} шт.)", "Local Time Machine snapshots ({})"),
        Template("Размер кэша {s}. Пробный запуск Homebrew нашёл объектов: {}. Показана оценка менеджера.",
                 "Cache size: {s}. Items found by the Homebrew dry run: {}. The size shown is Homebrew's own estimate."),
        // Temporary files, worktrees and leftovers
        Template("Временные файлы · {}", "Temporary files · {}"),
        Template("Рабочая копия · {}", "Worktree · {}"),
        Template("Служба без программы: {}", "Service without an app: {}"),
        Template("Копирование прервалось {}. Восстановить устройство из этой копии нельзя.",
                 "The backup was interrupted on {}. A device cannot be restored from it."),
        // SafetyGuard
        Template("Заблокировано SafetyGuard: {t}", "Blocked by SafetyGuard: {t}"),
        Template("Симлинк ведёт в защищённый путь ({}): {t}", "The symlink leads to a protected path ({}): {t}"),
        Template("Образ диска Docker занимает {}, освободится только неиспользуемая часть. Очищать можно только штатной командой `docker system prune`, не удаляя Docker.raw вручную.",
                 "The Docker disk image takes {}. Only its unused part will be freed. Clean it only with the standard `docker system prune` command. Do not delete Docker.raw by hand."),
        Template("Защищённый системный или приватный путь ({}).", "Protected system or private path ({})."),
        Template("Git-репозиторий содержит {t} — удаление закрыто.", "The Git repository has {t}. Removal is off."),
        Template("Используется запущенным процессом ({}) — закройте приложение перед очисткой.",
                 "In use by a running process ({}). Close the app before cleaning."),
        Template("Виртуальная машина сейчас запущена ({}) — остановите её перед удалением.",
                 "The virtual machine is running ({}). Stop it before removing."),
        Template("Проект используется процессами: {}", "The project is in use by: {}"),
        // ActionExecutor and action names stored in the log
        Template("[DRY-RUN] {t} → {}", "[DRY-RUN] {t} → {}"),
        Template("Команда: {}", "Command: {}"),
        Template("Выгрузить агент {} и в Корзину", "Unload agent {} and move to Trash"),
        Template("Выполнено: {}", "Completed: {}"),
        Template("Ошибка ({}): {}", "Error ({}): {}"),
        Template("Ошибка launchctl bootout: {}", "launchctl bootout error: {}"),
        Template("Ошибка переноса в Корзину: {}", "Could not move to Trash: {}"),
        // AI, monitor, updater and iCloud messages
        Template("Ошибка сервиса ИИ (HTTP {}).", "AI provider error (HTTP {})."),
        Template("Папка {} выросла на +{s} (свободно {s}).", "Folder {} grew by +{s} ({s} free)."),
        Template("Свободное место уменьшилось на {s} (осталось {s}).", "Free space dropped by {s} ({s} left)."),
        Template("Мало свободного места на диске: осталось {s}.", "Low disk space: {s} left."),
        Template("В релизе {} отсутствует .zip ассет.", "Release {} has no .zip asset."),
        Template("Скачиваю релиз {}...", "Downloading release {}..."),
        Template("Ошибка загрузки ассета: HTTP {}", "Could not download the asset: HTTP {}"),
        Template("Ошибка сети при загрузке: {}", "Network error while downloading: {}"),
        Template("Ошибка распаковки ditto: {}", "ditto could not unpack the archive: {}"),
        Template("Обновление {} проверено и готово к перезапуску.", "Update {} is verified and ready to relaunch."),
        Template("Ошибка подготовки обновления: {}", "Could not prepare the update: {}"),
        Template("update.sh не найден в {}", "update.sh was not found in {}"),
        Template("update.sh завершился с кодом {}", "update.sh exited with code {}"),
        Template("Не удалось выгрузить из локального кэша iCloud: {}", "Could not remove the local iCloud copy: {}"),
        Template("Менялось {} дн. назад.", "Changed {} d ago."),
        Template("Не менялось {} дн.", "Unchanged for {} days."),
        Template("Рядом есть версия {}, но этот файл появился позже.", "Version {} is next to it, but this file was made later."),
        Template("Рядом есть версия {}, но эта может быть нужна другому проекту.", "Version {} is next to it, but another project may need this one."),
        Template("Рядом есть версия {}, но прежний выпуск может понадобиться для отката.", "Version {} is next to it, but an earlier release may be needed for a rollback."),
        Template("Рядом есть версия {}.", "Version {} is next to it."),
        Template("Найденным проектам Gradle {} не нужен, но папка недавно менялась.", "The projects found do not need Gradle {}, but the folder changed recently."),
        Template("Gradle {} нужен только рабочим копиям Git, но не основным проектам.", "Only Git worktrees need Gradle {}, the main projects do not."),
        Template("Ни один найденный проект не использует Gradle {}.", "None of the projects found uses Gradle {}."),
        Template("Похоже на старое, но упоминается в проекте {}.", "Looks old, but project {} mentions it."),
        Template("Упоминается в проекте {}.", "Mentioned in project {}."),
        Template("Эта часть не менялась {} дн., но сам проект в работе.", "This part is unchanged for {} days, but the project is in use."),
        Template("Проект не менялся {} дн.", "The project is unchanged for {} days."),
        Template("Папка сборки {}; оценка простоя по метаданным {} дн.", "Build folder of {}, idle for about {} days by file dates."),
        Template("Крупный файл ({}), не открывали {} дн.", "Large file ({}), not opened for {} days."),
        // Rule names built from an application name. They only look at the ending, so they go last.
        Template("{} · сеть", "{} · network"),
        Template("{} · журналы", "{} · logs"),
        Template("{} · обновления", "{} · updates"),
        Template("{} · кэш графики", "{} · graphics cache"),
        Template("{} · модули Metal", "{} · Metal modules"),
        Template("Codex · браузер · {}", "Codex · browser · {}"),
        Template("{t} · {}", "{t} · {}")
    ]

    static let phrases: [String: String] = [
        // MARK: Freshness
        "Сборочные артефакты проектов": "Project build folders",
        "Проверьте локальные изменения и доступность зависимостей перед повторной сборкой.":
            "Before building again, check local edits and whether dependencies are available.",
        "Сверяю находки с проектами...": "Comparing the items with your projects...",
        "Менялось за последние сутки.": "Changed within the last day.",
        "Самая новая версия из лежащих рядом.": "The newest of the versions next to it.",
        "Нет признаков, по которым можно судить.": "Nothing here shows whether it is needed.",
        "Рядом есть более поздний файл с тем же именем.": "A later file with the same name is next to it.",
        "Не удалось проверить, нужен ли файл проектам.": "Could not check whether projects need it.",
        "Проект сейчас открыт.": "The project is open now.",
        "Проектом пользовались за последние две недели.": "The project was used in the last two weeks.",
        "Отдельная версия внутри папки, остальное содержимое не затрагивается.": "One version inside the folder. The rest of it is not touched.",
        "Старые выпуски проектов": "Old project releases",
        "Файл хранится в Git, или в проекте есть неопубликованные изменения.": "The file is kept in Git, or the project has unpublished changes.",
        "Собранный пакет прежней версии проекта.": "A built package of an earlier project version.",
        "Для возврата к этой версии пакет придётся собрать заново.": "To return to this version, the package has to be built again.",
        // MARK: Temporary files, worktrees and leftovers
        "Временные файлы": "Temporary files",
        "Лежит во временной папке и не менялось больше недели.": "In a temporary folder and unchanged for over a week.",
        "Проверьте, что программа, создавшая файлы, закончила работу.": "Make sure the app that created the files is done with them.",
        "Внутри есть базы, ключи или репозитории.": "It contains databases, keys or repositories.",
        "Часть файлов менялась за последнюю неделю, внутри могут быть базы, ключи или репозитории.":
            "Some files changed within the last week. It may contain databases, keys or repositories.",
        "Закончите работу в программе, которая их создала, и повторите проверку.": "Finish the work in the app that created them and scan again.",
        "Рабочие копии Git": "Git worktrees",
        "Удалите командой git worktree remove. Файлы вне Git, например .env, исчезнут вместе с папкой.":
            "Remove it with git worktree remove. Files outside Git, such as .env, go away with the folder.",
        "Оставьте копию, пока работа в ней не закончена.": "Keep it until the work in it is finished.",
        "Изменений нет, все коммиты уже есть в основной копии.": "No changes, and every commit is already in the main checkout.",
        "Есть коммиты, которых нет в основной копии.": "It has commits that are not in the main checkout.",
        "Есть незакоммиченные изменения.": "It has uncommitted changes.",
        "Копия сейчас используется.": "It is in use right now.",
        "Состояние копии не удалось проверить.": "Its state could not be checked.",
        "Установщик, который Homebrew хранит после установки программы.": "The installer Homebrew keeps after installing the app.",
        "Установленная программа продолжит работать. Для переустановки файл скачается снова.":
            "The installed app keeps working. Reinstalling downloads the file again.",
        "Незавершённая копия iPhone или iPad": "Unfinished iPhone or iPad backup",
        "Удалите её в Finder: выберите устройство и нажмите «Управлять копиями».":
            "Remove it in Finder: select the device and click Manage Backups.",
        "В папках программ нет ни одной программы этого разработчика.": "The application folders have no app from this developer.",
        "CliCla не удаляет системные службы. Нужен деинсталлятор разработчика или пароль администратора.":
            "CliCla does not remove system services. Use the developer's uninstaller or an administrator password.",
        "Скачанные пакеты обновлений программы.": "Downloaded update packages of the app.",
        "Закройте программу. Незавершённое обновление скачается снова.": "Quit the app. An unfinished update will be downloaded again.",
        "Папка лежит среди кэшей, но CliCla не знает её формат.": "The folder is among the caches, but CliCla does not know its format.",
        "Проверьте содержимое. Скачанное или собранное программой придётся получать заново.":
            "Check the contents. Whatever the app downloaded or built will have to be fetched again.",

        // MARK: Categories
        "Инструменты разработки": "Developer tools",
        "AI и Dev кэши": "AI and dev caches",
        "Xcode / Разработка": "Xcode / Development",
        "VM и AI-рантаймы": "VMs and AI runtimes",
        "Кэши браузеров": "Browser caches",
        "Кэши приложений": "App caches",
        "Кэши видеокарты": "GPU caches",
        "Кэши сборки": "Build caches",
        "Системные логи": "System logs",
        "Резервные копии": "Backups",
        "Защищённые данные": "Protected data",
        "Установщики в Загрузках": "Installers in Downloads",
        "Остатки удалённых программ": "Leftovers of removed apps",
        "Снимки APFS": "APFS snapshots",
        "Серая зона (AI)": "Gray Zone (AI)",

        // MARK: DefaultRules
        "Временные пакеты npx": "Temporary npx packages",
        "Зависимости команд npx. Проверьте незавершённые задачи и доступность пакетов.":
            "Dependencies of npx commands. Check for unfinished tasks and that the packages are still available.",
        "Потребуется повторная загрузка. Локальные изменения могут быть утрачены.":
            "They will have to be downloaded again. Local changes may be lost.",
        "Кэш браузеров Puppeteer": "Puppeteer browser cache",
        "Скачанные бинарники Chromium для Puppeteer.": "Chromium binaries downloaded for Puppeteer.",
        "Скрипты на Puppeteer не запустятся до команды `npx puppeteer browsers install`.":
            "Puppeteer scripts will not start until you run `npx puppeteer browsers install`.",
        "Кэш браузеров Playwright": "Playwright browser cache",
        "Скачанные браузеры Chromium/WebKit/Firefox для Playwright.": "Chromium/WebKit/Firefox browsers downloaded for Playwright.",
        "Тесты не запустятся до команды `npx playwright install`.": "Tests will not start until you run `npx playwright install`.",
        "Кэш моделей HuggingFace": "HuggingFace model cache",
        "Закэшированные веса и токенизаторы моделей HuggingFace.": "Cached HuggingFace model weights and tokenizers.",
        "Модели скачаются повторно при обращении.": "Models will be downloaded again when used.",
        "Кэш Claude Desktop": "Claude Desktop cache",
        "HTTP/Electron-кэш приложения Claude.": "HTTP/Electron cache of the Claude app.",
        "Пересоздастся при следующем запуске Claude.": "Recreated the next time Claude starts.",
        "Архивы установщика Arduino (staging)": "Arduino installer archives (staging)",
        "Скачанные архивы пакетов плат Arduino/ESP32; сами установленные SDK лежат в packages/.":
            "Downloaded Arduino/ESP32 board package archives. The installed SDKs are stored in packages/.",
        "Установленные платы ESP32/Arduino не пострадают.": "Installed ESP32/Arduino boards are not affected.",
        "Промежуточные артефакты сборки и индексы Xcode.": "Intermediate Xcode build artifacts and indexes.",
        "Следующая сборка проектов в Xcode займёт чуть больше времени.": "The next Xcode build will take a little longer.",
        "Кэш пакетов npm": "npm package cache",
        "Локальный кэш скачанных npm-архивов.": "Local cache of downloaded npm archives.",
        "Пакеты перекачаются при `npm install`.": "Packages will be downloaded again by `npm install`.",
        "Кэш пакетов Python (pip)": "Python package cache (pip)",
        "Закэшированные wheel-файлы Python.": "Cached Python wheel files.",
        "Перекачаются при следующей установке библиотек.": "Downloaded again the next time you install libraries.",
        "Кэш Swift Package Manager": "Swift Package Manager cache",
        "Кэш скачанных Swift-пакетов.": "Cache of downloaded Swift packages.",
        "Перекачается при `swift package resolve`.": "Downloaded again by `swift package resolve`.",
        "Кэш SwiftLint": "SwiftLint cache",
        "Кэш проверок линтера SwiftLint.": "Cached SwiftLint results.",
        "Пересоздастся при следующей проверке.": "Recreated on the next lint run.",
        "Кэш компилятора Next.js SWC": "Next.js SWC compiler cache",
        "Закэшированные бинарники SWC для Next.js.": "Cached SWC binaries for Next.js.",
        "Перекачаются при сборке Next.js.": "Downloaded again during a Next.js build.",
        "Кэш CocoaPods": "CocoaPods cache",
        "Закэшированные поды CocoaPods.": "Cached CocoaPods pods.",
        "Перекачаются при `pod install`.": "Downloaded again by `pod install`.",
        "Кэш Yarn": "Yarn cache",
        "Локальный кэш пакетов Yarn.": "Local Yarn package cache.",
        "Перекачается при `yarn install`.": "Downloaded again by `yarn install`.",
        "Кэш компиляции Go": "Go build cache",
        "Промежуточные объектные файлы компилятора Go.": "Intermediate object files of the Go compiler.",
        "Пересоберутся при следующем `go build`.": "Rebuilt by the next `go build`.",
        "Кэш Python uv": "Python uv cache",
        "Кэш пакетов и wheel-файлов менеджера uv.": "Packages and wheel files cached by the uv manager.",
        "Перекачается при следующей установке зависимостей.": "Downloaded again the next time you install dependencies.",
        "Кэш пакетов Bun": "Bun package cache",
        "Глобальный кэш установленных пакетов Bun.": "Global cache of installed Bun packages.",
        "Перекачается при `bun install`.": "Downloaded again by `bun install`.",
        "Хранилище кэша pnpm": "pnpm store",
        "Глобальный content-addressable store pnpm (использует APFS-клоны/хардлинки).":
            "Global content-addressable pnpm store (uses APFS clones and hard links).",
        "После удаления `pnpm install` перекачает пакеты; проекты с хардлинками сохранят файлы.":
            "After removal `pnpm install` will download packages again. Projects with hard links keep their files.",
        "Кэш CoreSimulator (Xcode)": "CoreSimulator cache (Xcode)",
        "Временные dyld-кэши симуляторов iOS.": "Temporary dyld caches of iOS simulators.",
        "Пересоздадутся автоматически при следующем запуске симулятора.": "Recreated automatically the next time a simulator starts.",
        "Кэш IDE JetBrains": "JetBrains IDE cache",
        "Индексы и кэши IntelliJ / PyCharm / WebStorm.": "IntelliJ / PyCharm / WebStorm indexes and caches.",
        "IDE переиндексирует проекты при следующем открытии.": "The IDE will reindex projects the next time they are opened.",
        "Кэш Deno": "Deno cache",
        "Закэшированные модули и скомпилированные скрипты Deno.": "Cached Deno modules and compiled scripts.",
        "Перекачаются при следующем запуске.": "Downloaded again on the next run.",
        "Архивы сборок Xcode (.xcarchive)": "Xcode build archives (.xcarchive)",
        "Старые релизные архивы приложений Xcode и dSYM-символы.": "Old Xcode release archives and dSYM symbols.",
        "Удалятся старые архивы сборок; проверьте, нужны ли dSYM для краш-репортов.":
            "Old build archives will be removed. Check whether you need the dSYMs for crash reports.",
        "Локальные модели Ollama": "Local Ollama models",
        "Скачанные веса локальных LLM для Ollama.": "Downloaded weights of local LLMs for Ollama.",
        "Модели придётся скачать повторно через `ollama pull`.": "Models will have to be downloaded again with `ollama pull`.",
        "Android SDK и эмуляторы": "Android SDK and emulators",
        "Платформы, NDK и образы Android-эмуляторов.": "Android platforms, NDK and emulator images.",
        "Удаляйте только если не разрабатываете под Android.": "Remove only if you do not develop for Android.",
        "Виртуальная машина Claude Cowork": "Claude Cowork virtual machine",
        "Образ виртуальной машины Claude Desktop / Cowork.": "Virtual machine image of Claude Desktop / Cowork.",
        "Перекачается заново при запуске Cowork; временные файлы внутри VM удалятся.":
            "Downloaded again when Cowork starts. Temporary files inside the VM will be removed.",
        "Символы отладки iOS (Xcode DeviceSupport)": "iOS debug symbols (Xcode DeviceSupport)",
        "Символы отладки для подключавшихся iPhone/iPad.": "Debug symbols for iPhones and iPads connected earlier.",
        "Xcode заново скачает их при следующем подключении iPhone для отладки.":
            "Xcode will download them again the next time you connect an iPhone for debugging.",
        "Рантаймы Codex": "Codex runtimes",
        "Закэшированные среды выполнения Codex.": "Cached Codex runtime environments.",
        "Перекачаются при повторном использовании.": "Downloaded again when used.",
        "Кэш Gradle": "Gradle cache",
        "Кэш зависимостей и сборок Gradle (Android/JVM).": "Gradle dependency and build cache (Android/JVM).",
        "Зависимости перекачаются при следующей сборке Gradle.": "Dependencies will be downloaded again on the next Gradle build.",
        "Кэш крейтов Rust (Cargo)": "Rust crate cache (Cargo)",
        "Скачанные архивы крейтов Cargo.": "Downloaded Cargo crate archives.",
        "Перекачаются при следующей сборке Rust-проекта.": "Downloaded again on the next Rust project build.",
        "SDK для ESP32 (Arduino)": "ESP32 SDK (Arduino)",
        "Установленный компилятор и SDK для микроконтроллеров ESP32.": "Installed compiler and SDK for ESP32 microcontrollers.",
        "Если вы прошиваете ESP32 — оставьте; иначе можно удалить и переустановить позже.":
            "Keep it if you flash ESP32 boards. Otherwise you can remove it and reinstall later.",
        "Кэш Google Chrome": "Google Chrome cache",
        "Временные веб-ресурсы, изображения и медиа-кэш браузера Chrome.": "Temporary web resources, images and media cache of Chrome.",
        "Вкладки, пароли и куки не пострадают; страницы перекэшируются при открытии.":
            "Tabs, passwords and cookies are not affected. Pages are cached again when opened.",
        "Кэш браузера Arc": "Arc browser cache",
        "HTTP и медиа-кэш браузера Arc.": "HTTP and media cache of the Arc browser.",
        "Пространства, вкладки и сессии сохранятся.": "Spaces, tabs and sessions are kept.",
        "Кэш Brave Browser": "Brave Browser cache",
        "Временные файлы и кэш веб-страниц Brave.": "Brave temporary files and web page cache.",
        "Закладки, куки и настройки останутся нетронутыми.": "Bookmarks, cookies and settings stay untouched.",
        "Кэш Mozilla Firefox": "Mozilla Firefox cache",
        "Дисковый кэш веб-страниц Firefox.": "Firefox disk cache of web pages.",
        "Профиль, пароли и вкладки не затрагиваются.": "Your profile, passwords and tabs are not affected.",
        "Кэш Microsoft Edge": "Microsoft Edge cache",
        "Дисковый веб-кэш браузера Microsoft Edge.": "Microsoft Edge disk cache of web pages.",
        "Сессии и пароли сохраняются.": "Sessions and passwords are kept.",
        "Медиа-кэш Spotify": "Spotify media cache",
        "Прослушанные треки и обложки Spotify. Если есть загрузки для работы без сети, папка защищена.": "Played Spotify tracks and cover art. The folder is protected if you have offline downloads.",
        "Пакеты скачаются снова. Инструменты, запущенные через uvx, могут остановиться.": "Packages will be downloaded again. Tools started with uvx may stop working.",
        "В Spotify есть загрузки для работы без сети. Очистка может удалить и их.": "Spotify has offline downloads. Cleaning may remove them too.",
        "Скачается снова, когда понадобится. Нужен интернет.": "Downloaded again when needed. Requires internet.",
        "Копии уже установленных пакетов. Проекты и настройки не затрагиваются.": "Copies of packages you already installed. Projects and settings are not affected.",
        "Yarn · пакеты": "Yarn · packages",
        "Dart и Flutter · пакеты": "Dart and Flutter · packages",
        "Prisma · движки": "Prisma · engines",
        "Elixir Hex · пакеты": "Elixir Hex · packages",
        "Erlang Rebar3 · пакеты": "Erlang Rebar3 · packages",
        "PHP Composer · пакеты": "PHP Composer · packages",
        "Ruby Bundler · пакеты": "Ruby Bundler · packages",
        "OCaml opam · загрузки": "OCaml opam · downloads",
        "Swift · пакеты": "Swift · packages",
        "nvm · загрузки": "nvm · downloads",
        "pyenv · загрузки": "pyenv · downloads",
        "rbenv · загрузки": "rbenv · downloads",
        "Архивы установленных версий Node.js. Сами версии остаются.": "Archives of installed Node.js versions. The versions themselves stay.",
        "Архивы установленных версий Python. Сами версии остаются.": "Archives of installed Python versions. The versions themselves stay.",
        "Архивы установленных версий Ruby. Сами версии остаются.": "Archives of installed Ruby versions. The versions themselves stay.",
        "Go · сборка": "Go · build",
        "Android · сборка": "Android · build",
        "Bazel · сборка": "Bazel · build",
        "Промежуточные файлы сборки. Код и модули остаются.": "Intermediate build files. Code and modules stay.",
        "Следующая сборка займёт больше времени.": "The next build will take longer.",
        "Xcode · документация": "Xcode · documentation",
        "Загруженная справка для разработчиков.": "Downloaded developer documentation.",
        "Code · загрузки расширений": "Code · extension downloads",
        "Cursor · загрузки расширений": "Cursor · extension downloads",
        "Установочные файлы расширений. Установленные расширения остаются.": "Extension installers. Installed extensions stay.",
        "Python uv · пакеты": "Python uv · packages",
        "Скачанные и собранные пакеты Python.": "Downloaded and built Python packages.",
        "Go · модули": "Go · modules",
        "Скачанные зависимости проектов на Go.": "Downloaded dependencies of Go projects.",
        "Следующая сборка скачает их снова. Ваши правки внутри этой папки потеряются.": "The next build downloads them again. Your own edits inside this folder will be lost.",
        "Gradle · версии": "Gradle · versions",
        "Скачанные версии Gradle.": "Downloaded Gradle versions.",
        "pre-commit · окружения": "pre-commit · environments",
        "Инструменты, которые проверяют код перед коммитом.": "Tools that check code before a commit.",
        "Установятся заново при следующем коммите. Он займёт больше времени.": "Installed again on the next commit, which will take longer.",
        "pnpm · хранилище": "pnpm · store",
        "Conda · пакеты": "Conda · packages",
        "Общее хранилище пакетов. Проекты могут ссылаться на те же файлы.": "Shared package store. Projects may link to the same files.",
        "Освободится меньше, чем показано, если пакеты используются в проектах.": "Frees less than shown if projects use these packages.",
        "Firebase · эмуляторы": "Firebase · emulators",
        "Скачанные программы эмуляторов.": "Downloaded emulator programs.",
        "Ivy · пакеты": "Ivy · packages",
        "Скачанные библиотеки Java и Scala.": "Downloaded Java and Scala libraries.",
        "Vagrant · образы": "Vagrant · images",
        "Скачанные образы виртуальных машин.": "Downloaded virtual machine images.",
        "Образы придётся скачать снова. Собственный образ не восстановится.": "Images must be downloaded again. An image you built yourself cannot be restored.",
        "Файлы для отладки подключённых устройств.": "Files for debugging connected devices.",
        "Xcode скопирует их снова при подключении устройства.": "Xcode copies them again when you connect the device.",
        "Анализ фото · E5RT": "Photo analysis · E5RT",
        "Рабочие копии видео и звука Premiere Pro и After Effects. Исходники остаются.": "Working copies of Premiere Pro and After Effects video and audio. Your originals stay.",
        "Закройте программы Adobe. Большие проекты откроются дольше.": "Close Adobe apps. Large projects will take longer to open.",
        "iPhone · обновления": "iPhone · updates",
        "Загруженные обновления iOS для установки через Mac.": "Downloaded iOS updates for installing from your Mac.",
        "Finder скачает обновление снова, если оно понадобится.": "Finder downloads the update again if it is needed.",
        "Видеообои macOS": "macOS video wallpapers",
        "Загруженные видео для обоев и заставки.": "Downloaded wallpaper and screen saver videos.",
        "Выбранные видео скачаются снова.": "The selected videos will be downloaded again.",
        "Индексы и кэши IDE JetBrains. История правок и настройки остаются.": "JetBrains IDE indexes and caches. Edit history and settings stay.",
        "Закэшированные треки и обложки Spotify.": "Cached Spotify tracks and cover art.",
        "Треки будут подгружаться потоково заново.": "Tracks will be streamed again.",
        "Кэш байткода VS Code": "VS Code bytecode cache",
        "Кэш V8-компиляции старых версий VS Code.": "V8 compilation cache of old VS Code versions.",
        "Пересоздастся при следующем запуске VS Code.": "Recreated the next time VS Code starts.",
        "Кэш SwiftUI Previews (Xcode)": "SwiftUI Previews cache (Xcode)",
        "Временные симуляторы и артефакты холста SwiftUI Previews.": "Temporary simulators and canvas artifacts of SwiftUI Previews.",
        "Xcode пересоздаст превью при следующем открытии Canvas.": "Xcode will recreate previews the next time Canvas is opened.",
        "Отчёты о сбоях (DiagnosticReports)": "Crash reports (DiagnosticReports)",
        "Старые краш-логи и диагностические дампы macOS.": "Old macOS crash logs and diagnostic dumps.",
        "Работа приложений не пострадает.": "Apps are not affected.",
        "Пользовательские логи (~/Library/Logs)": "User logs (~/Library/Logs)",
        "Журналы работы установленных приложений и сервисов.": "Logs of installed apps and services.",
        "Старые логи уйдут в Корзину; активные сервисы создадут новые файлы.":
            "Old logs go to the Trash. Active services will create new files.",
        "Репозиторий кэша Maven (.m2)": "Maven cache repository (.m2)",
        "Локальный кэш JAR-зависимостей Apache Maven.": "Local cache of Apache Maven JAR dependencies.",
        "Зависимости скачаются повторно при следующей сборке Maven.": "Dependencies will be downloaded again on the next Maven build.",
        "Кэш пакетов Dart / Flutter (.pub-cache)": "Dart / Flutter package cache (.pub-cache)",
        "Скачанные пакеты pub.dev для Dart и Flutter.": "Packages downloaded from pub.dev for Dart and Flutter.",
        "Перекачаются командой `flutter pub get`.": "Downloaded again by `flutter pub get`.",
        "Кэш пакетов PHP Composer": "PHP Composer package cache",
        "Скачанные архивы пакетов Composer.": "Downloaded Composer package archives.",
        "Перекачаются при `composer install`.": "Downloaded again by `composer install`.",
        "Кэш пакетов .NET NuGet": ".NET NuGet package cache",
        "Глобальный кэш пакетов NuGet для .NET / C#.": "Global NuGet package cache for .NET / C#.",
        "Восстановится при `dotnet restore`.": "Restored by `dotnet restore`.",
        "Локальные модели LM Studio": "Local LM Studio models",
        "Скачанные GGUF/MLX веса локальных LLM для LM Studio.": "Downloaded GGUF/MLX weights of local LLMs for LM Studio.",
        "Модели придётся скачать заново внутри LM Studio.": "Models will have to be downloaded again in LM Studio.",
        "Локальные резервные копии iPhone/iPad": "Local iPhone/iPad backups",
        "Полные локальные бэкапы iOS-устройств через Finder/iTunes.": "Full local iOS device backups made with Finder/iTunes.",
        "Управляйте резервными копиями через Finder.": "Manage backups in Finder.",

        // MARK: CacheCatalog
        "Кэш создастся заново. Первый запуск может занять больше времени.":
            "The cache will be recreated. The first launch may take longer.",
        "Только сетевые ресурсы. История, вкладки, пароли и данные сайтов остаются на месте.":
            "Network resources only. History, tabs, passwords and website data stay in place.",
        "Закройте Safari. При следующем открытии сайты загрузят ресурсы заново.":
            "Close Safari. Websites will load their resources again the next time you open them.",
        "Файловая часть сетевого кэша. Базы и настройки не затрагиваются.":
            "File part of the network cache. Databases and settings are not affected.",
        "Закройте приложение. Ресурсы загрузятся повторно.": "Close the app. Resources will be downloaded again.",
        "Скомпилированные ресурсы локальных моделей. Не включает установленные модели.":
            "Compiled resources of on-device models. Installed models are not included.",
        "Повторная компиляция может потребовать времени и энергии.": "Recompiling may take time and energy.",
        "Диагностика установки пакетов.": "Package installation diagnostics.",
        "Старые сведения об ошибках будут недоступны.": "Old error details will no longer be available.",
        "Диагностические журналы приложения.": "Diagnostic logs of the app.",
        "Сохраните журналы, если разбираете ошибку.": "Keep the logs if you are investigating a problem.",
        "Сетевой кэш. Для повторной загрузки потребуется интернет.": "Network cache. Downloading it again requires an internet connection.",
        "Скомпилированные скрипты интерфейса.": "Compiled interface scripts.",
        "Кэш отрисовки и шейдеров.": "Rendering and shader cache.",
        "Копии сетевых ресурсов и скриптов встроенного браузера. Профиль остаётся на месте.":
            "Copies of network resources and scripts of the built-in browser. The profile stays in place.",
        "Заголовки для сборки нативных модулей.": "Headers for building native modules.",
        "Для следующей сборки может потребоваться интернет и доступ к нужной версии Node.js.":
            "The next build may need an internet connection and access to the required Node.js version.",
        "Пакеты установщика и служебные данные обновления.": "Installer packages and internal update data.",
        "Завершите обновление в Gemini. Автоматическая очистка недоступна.":
            "Finish the update in Gemini. Automatic cleanup is not available.",
        "Игры · сеть": "Games · network",
        "Медиатека iCloud · сеть": "iCloud library · network",
        "Файловый кэш сетевых ресурсов приложения.": "File cache of the app's network resources.",
        "Может потребоваться повторное скачивание.": "It may have to be downloaded again.",
        "Здесь могут находиться подготовленные пакеты и состояние установки.":
            "May contain prepared packages and the installation state.",
        "Завершите обновление в самом приложении.": "Finish the update in the app itself.",
        "Anki · пакеты uv": "Anki · uv packages",
        "Архивы Python для установки Anki. Данные колод не входят в этот путь.":
            "Python archives used to install Anki. Deck data is not stored here.",
        "Проверьте доступность пакетов и завершите обновление Anki.": "Check that the packages are available and finish updating Anki.",
        "Справка macOS · индекс": "macOS Help · index",
        "Сгенерированный индекс справки приложений.": "Generated index of app help.",
        "Справка может временно работать медленнее.": "Help may be slower for a while.",
        "Справка macOS · ресурсы": "macOS Help · resources",
        "Локальные ресурсы справки.": "Local help resources.",
        "Может потребоваться сеть.": "A network connection may be required.",
        "Карты · ресурсы": "Maps · resources",
        "Здесь могут быть данные для работы без сети.": "May contain data for offline use.",
        "Управляйте офлайн-картами в приложении Карты.": "Manage offline maps in the Maps app.",
        "Telegram · медиа": "Telegram · media",
        "Секретные чаты могут содержать единственную копию вложения.": "Secret chats may hold the only copy of an attachment.",
        "Проверьте содержимое в Telegram → Данные и память → Использование памяти.":
            "Check the contents in Telegram → Data and Storage → Storage Usage.",
        "Скомпилированные модули Clang и Swift текущего пользователя.": "Compiled Clang and Swift modules of the current user.",
        "Следующая сборка заново скомпилирует модули.": "The next build will compile the modules again.",
        "Может потребоваться повторная загрузка веб-ресурсов.": "Web resources may have to be downloaded again.",
        "Завершение установки Claude не подтверждено. Пакеты защищены.":
            "Could not confirm that the Claude installation has finished. The packages are protected.",
        "Пакет Claude указан в текущем плане ShipIt. Его удаление может прервать установку.":
            "The current ShipIt plan refers to this Claude package. Removing it may interrupt the installation.",
        "Найден каталог ожидающего обновления Antigravity. Дождитесь завершения установки.":
            "A pending Antigravity update was found. Wait for the installation to finish.",

        // MARK: MetalShaderCache and GoBuildCache
        "Подготовленная графика (шейдеры). Сохранения, настройки и файлы программы хранятся отдельно.":
            "Prepared graphics (shaders). Saves, settings and app files are stored separately.",
        "Программа запущена. Закройте её перед очисткой.": "The app is running. Close it before cleaning.",
        "При следующем запуске программа подготовит графику заново. Игра может загружаться дольше.":
            "The app will prepare its graphics again on the next launch. A game may take longer to load.",
        "Кэш компиляции Go. Исходники, модули и компилятор остаются на месте.":
            "Go build cache. Sources, modules and the compiler stay in place.",
        "Завершите сборки. Следующая компиляция займёт больше времени.":
            "Finish any running builds. The next compilation will take longer.",

        // MARK: RulesEngine
        "Safari запущен или формат кэша не подтверждён. Закройте браузер и повторите проверку.":
            "Safari is running or the cache format could not be confirmed. Close the browser and scan again.",
        "Найдены признаки личных данных, репозитория или неполного обхода.":
            "Signs of personal data, a repository or an incomplete scan were found.",
        "Проверьте содержимое и наличие другой копии перед переносом в Корзину.":
            "Check the contents and make sure you have another copy before moving it to the Trash.",
        "Агент будет корректно выгружен через `launchctl bootout` и перенесён в Корзину.":
            "The agent will be unloaded with `launchctl bootout` and moved to the Trash.",
        "Здесь могут быть ваши данные или проекты, либо часть папки не удалось прочитать.":
            "This may hold your data or projects, or part of the folder could not be read.",
        "Не удалось определить, какой программе принадлежат эти данные. Возможно, они ещё нужны.":
            "Could not tell which app this data belongs to. It may still be needed.",
        "При удалении данные могут потеряться, поэтому CliCla их не трогает.": "Removing it could lose data, so CliCla leaves it alone.",

        // MARK: SystemMetricsCollector
        "Локальные APFS-снимки Time Machine занимают скрытое пространство («Системные данные»).":
            "Local Time Machine APFS snapshots take up hidden space (“System Data”).",
        "Будут удалены локальные снимки, внешние резервные копии не пострадают.":
            "Local snapshots will be deleted. External backups are not affected.",
        "Точный объём снимков APFS macOS вычисляет только при их прореживании.":
            "macOS calculates the exact size of APFS snapshots only when thinning them.",
        "Очистка Homebrew": "Homebrew cleanup",
        "Homebrew также может удалить устаревшие версии пакетов вне кэша. Проверьте brew cleanup -n --prune=all.":
            "Homebrew may also remove outdated package versions outside the cache. Check brew cleanup -n --prune=all.",
        "Недоступные симуляторы Xcode": "Unavailable Xcode simulators",
        "Устаревшие симуляторы iOS/watchOS от старых версий Xcode.": "Outdated iOS/watchOS simulators from old Xcode versions.",
        "Удалятся только недоступные симуляторы через штатный xcrun simctl.":
            "Only unavailable simulators will be deleted, using the standard xcrun simctl.",
        "Docker Desktop: неиспользуемые образы и кэш": "Docker Desktop: unused images and cache",
        "Образ диска Docker VM. Очищать можно только штатной командой `docker system prune`, не удаляя Docker.raw вручную.":
            "Docker VM disk image. Clean it only with the standard `docker system prune` command. Do not delete Docker.raw by hand.",
        "Удалятся остановленные контейнеры, неиспользуемые сети и dangling-образы.":
            "Stopped containers, unused networks and dangling images will be deleted.",
        "Требуется запущенный Docker Desktop; освободится часть объёма внутри Docker.raw.":
            "Docker Desktop must be running. Part of the space inside Docker.raw will be freed.",
        "Резервные копии iPhone/iPad (MobileSync)": "iPhone/iPad backups (MobileSync)",
        "Локальные бэкапы устройств iOS. Помечены как личные данные.": "Local iOS device backups. Marked as personal data.",
        "Удаление сотрёт локальные резервные копии iPhone/iPad.": "Removing this erases the local iPhone/iPad backups.",

        // MARK: SafetyGuard, FileIdentity and scanner warnings
        "Недопустимый путь.": "Invalid path.",
        "Путь не удалось разрешить.": "The path could not be resolved.",
        "Не удалось прочитать путь.": "The path could not be read.",
        "Защищённая корневая или системная директория.": "Protected root or system directory.",
        "Корень облачного хранилища или диска.": "The root of a cloud storage or a disk.",
        "Медиатека приложения «Фото».": "A Photos library.",
        "Неподдерживаемая команда или цель.": "Unsupported command or target.",
        "Путь агента не совпадает с проверенным путём.": "The agent path does not match the checked path.",
        "незакоммиченные изменения": "uncommitted changes",
        "неотправленные коммиты": "unpushed commits",
        "незакоммиченные изменения и неотправленные коммиты": "uncommitted changes and unpushed commits",
        "Исходный объект изменился или недоступен. Повторите сканирование.":
            "The original item changed or is unavailable. Scan again.",
        "Приложение сейчас запущено — закройте его перед удалением.": "The app is running. Close it before removing.",
        "Не найден файл фиксации версий зависимостей.": "No dependency lockfile was found.",

        // MARK: AIAnalyzer verdicts written by CliCla itself
        "Локальная проверка не подтвердила возможность восстановления данных.":
            "The local check could not confirm that the data can be recreated.",
        "Возможна потеря уникальных файлов. Удаление заблокировано.": "Unique files could be lost. Removal is blocked.",
        "Сохранить. Очистка заблокирована.": "Keep. Cleanup is blocked.",
        "Это подсказка ИИ. Проверьте сами перед удалением.": "This is an AI hint. Check it yourself before removing.",

        "Включите ИИ и проверьте API-ключ.": "Turn on AI and check the API key.",
        "Проверьте адрес провайдера. Локальный сервер должен работать на этом Mac.":
            "Check the provider address. A local server must run on this Mac.",
        "Укажите корректное имя модели.": "Enter a valid model name.",
        "Неполный или некорректный ответ ИИ. Результаты не применены.": "Incomplete or invalid AI response. Results were not applied.",
        "Провайдер отклонил API-ключ или доступ к модели.": "The provider rejected the API key or access to the model.",
        "Проверьте модель и адрес API.": "Check the model and the API address.",
        "Достигнут лимит запросов или оплаты. Повторите позже.": "Request or billing limit reached. Try again later.",

        // MARK: Scan progress
        "Проверяю диск и открытые приложения...": "Scanning the disk and running apps...",
        "Применяю правила очистки...": "Applying cleanup rules...",
        "ИИ анализирует нераспознанные папки...": "AI is reviewing unrecognized folders...",
        "Проверяю безопасность...": "Running safety checks...",

        // MARK: Updater
        "Некорректный ответ GitHub Releases API.": "Invalid response from the GitHub Releases API.",
        "Для установки требуются SHA-256, подпись Ed25519 и доверенный ключ.":
            "Installing requires a SHA-256 checksum, an Ed25519 signature and a trusted key.",
        "Проверяю SHA-256 и подпись Ed25519...": "Checking SHA-256 and the Ed25519 signature...",
        "Проверка SHA-256 не пройдена — установка прервана.": "The SHA-256 check failed. Installation stopped.",
        "Проверка подписи Ed25519 не пройдена — установка прервана.": "The Ed25519 signature check failed. Installation stopped.",
        "Распаковываю архив (ditto)...": "Unpacking the archive (ditto)...",
        "В архиве не найден CliCla.app/Contents/MacOS/CliClaApp.": "The archive does not contain CliCla.app/Contents/MacOS/CliClaApp.",
        "Подпись релиза отличается от установленной. Для сохранения разрешений обновите CliCla из локального репозитория.":
            "The release signature differs from the installed one. To keep permissions, update CliCla from the local repository.",
        "Планирую атомарную подмену /Applications/CliCla.app и перезапуск...": "Preparing to replace /Applications/CliCla.app and relaunch...",
        "Пустой ответ от update.sh --check": "Empty response from update.sh --check",

        // MARK: Large files and iCloud
        "Путь защищён или недоступен.": "The path is protected or unavailable.",
        "Локальная копия удалена; файл сохранён в iCloud.": "Local copy removed. The file is still in iCloud.",
        "Крупные и старые файлы": "Large and old files",
        "Будет перенесён в Корзину (можно восстановить).": "Will be moved to the Trash (can be restored).",

        // MARK: ActionExecutor
        "В Корзину": "Move to Trash",
        "Удалить напрямую": "Delete directly",
        "Пропущено по условиям расписания.": "Skipped by the schedule conditions.",
        "Заблокировано SafetyGuard.": "Blocked by SafetyGuard.",
        "Действие затрагивает исключённый путь.": "The action affects an excluded path.",
        "Нет данных об исходном объекте.": "No data about the original item.",
        "Не удалось подтвердить путь к кэшу Homebrew.": "Could not confirm the Homebrew cache path.",
        "План Homebrew изменился. Повторите сканирование.": "The Homebrew plan changed. Scan again.",
        "Объект изменился, содержит Git или недоступен для полной проверки.":
            "The item changed, contains Git data or could not be fully checked.",
        "Путь защищён Git. Проверьте индекс, локальные изменения и публикацию коммитов.":
            "The path is protected by Git. Check the index, local changes and unpushed commits.",
        "Повторная проверка не подтвердила безопасность содержимого.": "The second check could not confirm that the contents are safe to remove.",
        "Внутри есть ключи, пароли или резервные копии. Удалите объект в Finder, если уверены.":
            "It contains keys, passwords or backups. Remove it in Finder if you are sure.",
        "Внутри есть данные программы. Удалите их через саму программу или раздел «Удаление программ».":
            "It contains app data. Remove it in the app itself or in the Uninstaller section.",
        "Команда не закончила работу за 15 минут и остановлена. Часть данных могла удалиться.":
            "The command did not finish within 15 minutes and was stopped. Some data may have been removed.",
        "Внутри все контейнеры и тома Docker. Очистите их командой `docker system prune`.":
            "It holds all Docker containers and volumes. Clean them with `docker system prune`.",
        "В архиве другая программа.": "The archive contains another app.",
        "Версия в архиве не совпадает с версией релиза.": "The version in the archive does not match the release.",
        "Установлена такая же или более новая версия.": "The same or a newer version is installed.",
        "Структура кэша Go изменилась. Повторите проверку.": "The Go cache structure changed. Scan again.",
        "Программа запущена или формат кэша изменился. Закройте её и повторите проверку.":
            "The app is running or the cache format changed. Close the app and scan again.",
        "Safari открыт или кэш изменился. Повторите проверку.": "Safari is open or the cache changed. Scan again.",
        "Повторная проверка не подтвердила воспроизводимость данных.": "The second check could not confirm that the data can be recreated.",
        "Не удалось проверить открытые файлы.": "Could not check open files.",
        "Закройте приложения, использующие объект, и повторите проверку.": "Close the apps using this item and scan again.",
        "Путь изменился.": "The path changed.",
        "Перемещено в Корзину.": "Moved to Trash.",
        "Удалено из Корзины навсегда.": "Permanently deleted from the Trash.",
        "Осталось в Корзине: внутри есть репозиторий Git или файлы без доступа. Удалите в Finder.":
            "Left in the Trash: it contains a Git repository or files without access. Delete it in Finder.",
        "Удалено напрямую (O_NOFOLLOW).": "Deleted directly (O_NOFOLLOW).",
        "Не удалось подтвердить метку агента.": "Could not confirm the agent label.",
        "После выгрузки агента путь изменился.": "The path changed after the agent was unloaded."
    ]
}
