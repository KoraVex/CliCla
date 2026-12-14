import SwiftUI
import CliClaCore

struct PayloadInspectorSheet: View {
    let payload: SanitizedPayload?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Payload Inspector — точный буфер отправки в AI")
                        .font(.title3.bold())
                    if let payload {
                        Text("Элементов: \(payload.items.count) • Заблокировано приватных путей: \(payload.blockedPathsCount) • Отредактировано PII-сегментов: \(payload.redactedSegmentsCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Text("Ровно этот JSON (байт-в-байт) передаётся в выбранный AI-провайдер. Папки Documents/Desktop/Downloads/Pictures/Movies/.ssh/.aws заблокированы жёстко.")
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

    var body: some View {
        VStack(spacing: 0) {
            if vm.auditHistory.isEmpty {
                ContentUnavailableView(
                    "Журнал пуст",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Здесь записываются все Dry-Run и реальные операции очистки.")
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
        .navigationTitle("Журнал операций")
        .task { await vm.loadHistory() }
    }
}

struct SettingsView: View {
    @Bindable var vm: CleanerViewModel

    var body: some View {
        Form {
            Section(L10n.t("Язык интерфейса", "Interface Language", lang: vm.language)) {
                Picker(L10n.t("Язык", "Language", lang: vm.language), selection: $vm.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("AI-анализатор «серой зоны»") {
                Toggle("Включить AI-классификацию нераспознанных папок", isOn: $vm.aiConfig.isEnabled)

                Picker("Провайдер", selection: $vm.aiConfig.provider) {
                    ForEach(AIProviderKind.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .onChange(of: vm.aiConfig.provider) { _, newValue in
                    vm.aiConfig.endpointURL = newValue.defaultBaseURL
                    vm.aiConfig.model = newValue.defaultModel
                }

                TextField("Endpoint URL", text: $vm.aiConfig.endpointURL)
                TextField("Модель", text: $vm.aiConfig.model)
                SecureField("API-ключ (не нужен для Ollama/LM Studio)", text: $vm.aiConfig.apiKey)
            }

            Section("Система и правила") {
                Toggle("Запускать CliCla при входе в систему", isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { vm.setLaunchAtLogin($0) }
                ))
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Пользовательская база правил (rules.json)")
                        Text("Экспортируйте встроенные правила (\(DefaultRules.builtInRules.count) шт.), чтобы добавлять свои пути без пересборки.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Экспортировать и открыть") {
                        vm.exportDefaultRulesAndReveal()
                    }
                }
                if let msg = vm.rulesExportMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Section("Гарантии безопасности") {
                Label("Потолок риска для AI: максимум Группа B (никогда не удаляется автоматически).", systemImage: "shield.lefthalf.filled")
                Label("Личные папки (Documents, Desktop, Downloads, .ssh, .aws, Keychains) никогда не покидают устройство.", systemImage: "lock.fill")
                Label("Повторные проверки уже опознанных путей берутся из локального SQLite-кэша (0 токенов).", systemImage: "cylinder.split.1x2.fill")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Настройки AI")
    }
}
