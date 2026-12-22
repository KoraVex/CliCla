import SwiftUI
import CliClaCore

extension CleanerViewModel {
    func explainFile(_ path: String, finding: Finding? = nil) {
        guard pendingCleanup == nil, !isCleaning, fileQuestion == nil else { return }
        let match = finding ?? findings.first(where: { $0.path == path })
        fileQuestion = FileQuestion(path: path, finding: match)
    }

    func chooseFileToExplain() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { explainFile(url.path) }
    }
}

struct InsightButton: View {
    let language: AppLanguage
    let action: () -> Void
    var body: some View {
        let label = L10n.t("Объяснить с ИИ", "Explain with AI", lang: language)
        NeoButton(title: "", icon: .spark, compact: true, action: action)
            .help(label).accessibilityLabel(label)
    }
}

struct FileInsightView: View {
    let question: FileQuestion
    let vm: CleanerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var facts: InsightFacts?
    @State private var topic: String?
    @State private var message = ""
    @State private var busy = true
    @State private var withText = false
    @State private var attempt = 0

    private func t(_ ru: String, _ en: String) -> String { L10n.t(ru, en, lang: vm.language) }
    private func sampleLabel(_ sample: String) -> String {
        guard vm.language != .en else { return sample }
        let labels = ["video":"видео", "archive":"архивы", "diskImage":"образы", "vmOrModel":"VM и модели",
                      "document":"документы", "audio":"аудио", "image":"изображения", "database":"базы",
                      "executable":"программы", "other":"прочее", "folder":"папки"]
        return labels.reduce(sample) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }
    private func detail(_ kind: String) -> String {
        switch kind {
        case "invoice": t("Счёт или платёжный документ. Может понадобиться для отчётности или возврата.", "Invoice or payment record. May be needed for accounting or returns.")
        case "contract": t("Договор. Сохраните подписанную версию и приложения.", "Agreement. Keep the signed version and attachments.")
        case "spreadsheet": t("Таблица с данными или расчётами. Проверьте связанные отчёты.", "Spreadsheet. Other reports may rely on its data or formulas.")
        case "report": t("Отчёт. Убедитесь, что сохранились исходные данные и итоговая версия.", "Report. Check for source data and the final version.")
        case "presentation": t("Презентация. Экспорт в PDF может не содержать исходные слайды.", "Presentation. A PDF export may not preserve editable slides.")
        case "notes": t("Текст или заметки. Здесь могут быть единственные копии записей.", "Text or notes. This may be the only copy.")
        case "project", "sourceCode": t("Рабочий проект или исходный код. Проверьте локальные изменения и резервную копию.", "Project or source code. Check local changes and backups.")
        case "photograph", "video", "audio", "image": t("Медиафайл. Уменьшенная копия или облачная миниатюра не заменяет оригинал.", "Media. A preview or thumbnail may be the only other copy.")
        case "archive": t("Архив. В нём могут оставаться файлы, которых нет в распакованной папке.", "Archive. The extracted folder may be incomplete.")
        case "installer", "diskImage": t("Установщик или образ диска. Образ также может содержать личные данные.", "Installer or disk image. Images can also store personal files.")
        case "backup": t("Резервная копия. Сначала убедитесь, что есть другая рабочая копия.", "Backup. Verify another working copy first.")
        case "database": t("База данных программы. Удаление может повредить его состояние.", "Application database. Removing it can corrupt app state.")
        case "cache": t("Возможный кэш. Перед очисткой нужно подтвердить, что программа восстановит данные.", "Possible cache. Verify that the app can rebuild it.")
        case "logs": t("Журналы событий. Они помогают разобраться в сбоях.", "Logs. They help diagnose failures.")
        case "configuration": t("Настройки программы. Их удаление может сбросить параметры.", "Configuration. Removal may reset preferences.")
        case "vmOrModel": t("Виртуальный диск или модель. Может содержать рабочую среду.", "Virtual disk or model. May contain a working environment.")
        case "executable": t("Программа или библиотека. От неё могут зависеть другие программы.", "Program or library. Other apps may depend on it.")
        case "document": t("Документ. Проверьте содержимое и наличие другой копии.", "Document. Check its contents and any other copies.")
        case "folder": t("Папка. Перенос затронет все вложенные объекты.", "Folder. Moving it affects everything inside.")
        default: t("Назначение не удалось определить достаточно уверенно.", "Unable to identify this item with confidence.")
        }
    }

    private func advice(_ facts: InsightFacts) -> String {
        if facts.ignored { return t("Сохранить. Объект защищён исключениями.", "Keep. Covered by exclusions.") }
        if facts.project || !facts.localInput { return t("Сохранить. Автоматическая очистка здесь не предлагается.", "Keep. Automatic cleanup is not offered here.") }
        if let item = question.finding {
            if item.risk == .personal || item.isBlockedBySafety {
                return t("Сохранить. Защита CliCla блокирует очистку.", "Keep. CliCla blocks cleanup.")
            }
            if item.risk == .safe && item.source == .deterministicRule {
                return t("Похоже, это можно удалить через раздел «Безопасно» после новой проверки.", "This can probably be removed from the Safe section after a new scan.")
            }
            return t("Проверить вручную. Не удаляйте без подтверждения назначения.", "Review manually. Confirm the purpose before removing.")
        }
        return t("Пока сохранить. По этим признакам нельзя подтвердить, что другая копия существует.", "Keep for now. Another copy has not been verified.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                NeoIcon(glyph: .spark, size: 20, color: .black).frame(width: 40, height: 40).outlined(NeoTheme.lilac, depth: 3)
                Text(t("Что это за объект?", "What is this item?")).font(NeoTheme.display(21)).padding(.leading, 5)
                Spacer()
                NeoButton(title: t("Готово", "Done"), compact: true) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text((question.path as NSString).abbreviatingWithTildeInPath).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            Divider()
            if let facts {
                Text((facts.directory ? t("Папка", "Folder") : ByteFormat.string(facts.bytes)) + " · " + facts.modified.formatted()).foregroundStyle(NeoTheme.inkMuted)
                Text(advice(facts)).font(NeoTheme.heading(15))
                if facts.directory && !facts.sample.isEmpty {
                    Text(t("Типы внутри", "Sampled types") + " · " + sampleLabel(facts.sample)).font(NeoTheme.micro(11)).lineLimit(2)
                }
                if let rule = question.finding { Text(L10n.core(rule.explanation, lang: vm.language) + " " + L10n.core(rule.consequence, lang: vm.language)).lineLimit(5) }
                if !busy {
                    Text(topic != nil && topic != "unknown" ? t("Версия локальной модели", "On-device estimate") : t("По типу объекта", "By item type")).font(NeoTheme.label(12))
                    Text(detail(facts.project ? "project" : (topic == nil || topic == "unknown" ? facts.kind : topic!)))
                }
                if facts.canReadText && LocalFileInsight.available && !busy && !withText {
                    NeoButton(title: t("Уточнить по тексту на Mac", "Refine using text on Mac"), compact: true) { withText = true; attempt += 1 }
                    Text(facts.isPDF ? t("CliCla откроет PDF на Mac и передаст локальной модели до 1 200 символов первой страницы.", "CliCla opens the PDF locally and sends up to 1,200 first-page characters to the on-device model.") :
                         t("Только по этой кнопке модель прочтёт до 1 200 символов в начале файла.", "Only this button shares up to 1,200 initial characters with the on-device model.")).font(NeoTheme.micro(11))
                }
            }
            if busy { NeoLoading(title: t("Проверяю на Mac…", "Checking on Mac…")).frame(height: 70) }
            if !message.isEmpty { Text(message).font(NeoTheme.body(12)) }
            Divider()
            Label(t("Без облака и удаления. Выбор файлов не меняется.", "No cloud, deletion or selection changes."), systemImage: "lock.shield").font(NeoTheme.micro(11))
        }
        .padding(24).frame(width: 540).fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(NeoTheme.ink).neoSheet()
        .task(id: attempt) { await analyze() }
    }

    private func analyze() async {
        busy = true
        topic = nil
        message = ""
        defer { busy = false }
        let store = vm.orchestrator.ignoreStore
        let question = question
        let text = withText
        do {
            let (info, excerpt) = try await Task.detached(priority: .userInitiated) {
                let info = try InsightFacts.collect(question, ignore: store)
                return (info, text ? try info.excerpt(question) : nil)
            }.value
            try Task.checkCancellation()
            facts = info
            guard info.localInput else {
                message = t("Для этого объекта ИИ отключён.", "AI is disabled for this item.")
                return
            }
            guard LocalFileInsight.available else {
                message = t("Локальная модель Apple недоступна. Использованы правила CliCla.", "Apple’s on-device model is unavailable. Using CliCla rules.")
                return
            }
            let answer = try await LocalFileInsight.classify(info, excerpt: excerpt)
            try Task.checkCancellation()
            guard FileIdentity(path: question.path) == question.identity, !store.isIgnored(question.path) else {
                facts = nil
                throw CocoaError(.fileReadUnknown)
            }
            topic = answer
            message = text ? t("Использован фрагмент текста.", "Used a text excerpt.") :
                t("Проверены имя и тип объекта. Для папки учитываются типы до 128 записей. Содержимое файлов не читалось.", "Used name and type, plus up to 128 entry types for folders. File contents were not read.")
        } catch {
            if !Task.isCancelled {
                if text && (error as? CocoaError)?.code == .fileReadCorruptFile {
                    message = t("Нет доступного текста. Для защищённого PDF или скана используйте просмотр.", "No readable text. Preview protected PDFs or scans manually.")
                    return
                }
                message = facts == nil ? t("Объект изменился или недоступен. Выберите его заново.", "Item changed or unavailable. Select it again.") :
                    t("Модель не смогла уточнить назначение. Использованы правила CliCla.", "The model could not identify the purpose. Using CliCla rules.")
            }
        }
    }
}
