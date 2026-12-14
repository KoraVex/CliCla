import SwiftUI
import CliClaCore

struct PayloadInspectorSheet: View {
    let payload: SanitizedPayload?
    var language: AppLanguage = .ru
    @Environment(\.dismiss) private var dismiss

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("Payload Inspector — точный буфер отправки в AI", "Payload Inspector — Exact AI Request Buffer"))
                        .font(.title3.bold())
                    if let payload {
                        Text(t(
                            "Элементов: \(payload.items.count) • Заблокировано приватных путей: \(payload.blockedPathsCount) • Отредактировано PII-сегментов: \(payload.redactedSegmentsCount)",
                            "Items: \(payload.items.count) • Blocked private paths: \(payload.blockedPathsCount) • Redacted PII segments: \(payload.redactedSegmentsCount)"
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(t("Закрыть", "Close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Text(t(
                "Ровно этот JSON (байт-в-байт) передаётся в выбранный AI-провайдер. Папки Documents/Desktop/Downloads/Pictures/Movies/.ssh/.aws заблокированы жёстко.",
                "This exact UTF-8 JSON buffer (byte-for-byte) is sent to the configured AI provider. Documents/Desktop/Downloads/Pictures/Movies/.ssh/.aws are hard-blocked."
            ))
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                Text(payload?.exactJSONString ?? "[]")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 460)
    }
}

struct AuditLogView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            if vm.auditHistory.isEmpty {
                ContentUnavailableView(
                    t("Журнал пуст", "Audit Log Is Empty"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(t(
                        "Здесь записываются все Dry-Run и реальные операции очистки.",
                        "All Dry-Run and real cleanup operations are recorded here."
                    ))
                )
            } else {
                List(vm.auditHistory) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(entry.succeeded ? .green : .red)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.dryRun ? "DRY-RUN" : "REAL")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background((entry.dryRun ? Color.blue : Color.orange).opacity(0.18), in: Capsule())
                                Text(entry.actionDescription)
                                    .font(.subheadline.weight(.medium))
                            }
                            Text(entry.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text(entry.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ByteFormat.string(entry.estimatedBytes))
                                .font(.subheadline.monospacedDigit())
                            Text(entry.timestamp, style: .date)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(t("Журнал операций", "Audit Log"))
        .task { await vm.loadHistory() }
    }
}

struct SettingsView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        Form {
            Section(t("Язык интерфейса", "Interface Language")) {
                Picker(t("Язык", "Language"), selection: $vm.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section(t("AI-анализатор «серой зоны»", "Gray-Zone AI Triage")) {
                Toggle(t("Включить AI-классификацию нераспознанных папок", "Enable AI classification for unclassified folders"), isOn: $vm.aiConfig.isEnabled)

                Picker(t("Провайдер", "Provider"), selection: $vm.aiConfig.provider) {
                    ForEach(AIProviderKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .onChange(of: vm.aiConfig.provider) { _, newValue in
                    vm.aiConfig.endpointURL = newValue.defaultBaseURL
                    vm.aiConfig.model = newValue.defaultModel
                }

                TextField("Endpoint URL", text: $vm.aiConfig.endpointURL)
                TextField(t("Модель", "Model"), text: $vm.aiConfig.model)
                SecureField(t("API-ключ (не нужен для Ollama/LM Studio)", "API Key (not needed for Ollama/LM Studio)"), text: $vm.aiConfig.apiKey)
            }

            Section(t("Система и правила", "System & Rules")) {
                Toggle(t("Запускать CliCla при входе в систему", "Launch CliCla at login"), isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { vm.setLaunchAtLogin($0) }
                ))
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Пользовательская база правил (rules.json)", "Custom rules database (rules.json)"))
                        Text(t(
                            "Экспортируйте встроенные правила (\(DefaultRules.builtInRules.count) шт.), чтобы добавлять свои пути без пересборки.",
                            "Export built-in rules (\(DefaultRules.builtInRules.count) rules) to add your own paths without rebuilding."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(t("Экспортировать и открыть", "Export & Reveal")) {
                        vm.exportDefaultRulesAndReveal()
                    }
                }
                if let msg = vm.rulesExportMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Section(t("Напоминания об очистке", "Scheduled Clean Reminders")) {
                Picker(t("Частота напоминаний", "Reminder Schedule"), selection: $vm.reminderCadence) {
                    Text(t("Выключено", "Off")).tag(CleanReminderCadence.off)
                    Text(t("Раз в неделю", "Weekly")).tag(CleanReminderCadence.weekly)
                    Text(t("Раз в 2 недели", "Every 2 Weeks")).tag(CleanReminderCadence.biweekly)
                    Text(t("Раз в месяц", "Monthly")).tag(CleanReminderCadence.monthly)
                }
                Text(t(
                    "CliCla никогда не удаляет файлы молча в фоне — только присылает напоминание проверить Группу A.",
                    "CliCla never deletes files silently in the background — it only reminds you to review Group A."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section(t("Список исключений (Ignore List)", "Ignore List")) {
                if vm.ignoredPaths.isEmpty {
                    Text(t("Исключённых путей нет. Нажмите «Игнор» рядом с любой находкой, чтобы скрыть её.", "No ignored paths. Click \"Ignore\" next to any finding to hide it."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vm.ignoredPaths, id: \.self) { path in
                        HStack {
                            Text(path)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Spacer()
                            Button(t("Вернуть", "Restore")) {
                                vm.restoreIgnoredPath(path)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section(t("Гарантии безопасности", "Safety Guarantees")) {
                Label(t(
                    "Потолок риска для AI: максимум Группа B (никогда не удаляется автоматически).",
                    "LLM Risk Cap: AI verdicts are capped at Group B (never auto-selected)."
                ), systemImage: "shield.lefthalf.filled")
                Label(t(
                    "Личные папки (Documents, Desktop, Downloads, .ssh, .aws, Keychains) никогда не покидают устройство.",
                    "Personal folders (Documents, Desktop, Downloads, .ssh, .aws, Keychains) never leave your Mac."
                ), systemImage: "lock.fill")
                Label(t(
                    "Повторные проверки уже опознанных путей берутся из локального SQLite-кэша (0 токенов).",
                    "Previously classified paths are served from local SQLite cache (0 tokens)."
                ), systemImage: "cylinder.split.1x2.fill")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(t("Настройки", "Settings"))
    }
}
