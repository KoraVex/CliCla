import SwiftUI
import CliClaCore

struct SettingsView: View {
    @Bindable var vm: CleanerViewModel

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    var body: some View {
        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .sliders,
                title: t("Настройки", "Settings"),
                subtitle: t("Настройте проверку диска и поведение приложения.", "Customize disk checks and app behavior.")
            ) {
                Picker(t("Раздел настроек", "Settings section"), selection: $vm.settingsPage) {
                    Text(t("Основные", "General")).tag(SettingsPage.general)
                    Text(t("Анализ AI", "AI analysis")).tag(SettingsPage.ai)
                    Text(t("Защита", "Safety")).tag(SettingsPage.safety)
                    Text(t("Автоматизация", "Automation")).tag(SettingsPage.automation)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch vm.settingsPage {
                    case .automation: AutomationView(vm: vm)
                    case .general:
                        NeoPanel(title: t("ЯЗЫК ИНТЕРФЕЙСА", "INTERFACE LANGUAGE"), padding: 14) {
                            HStack(spacing: 8) {
                                ForEach(AppLanguage.allCases) { lang in
                                    let active = vm.language == lang
                                    Button { vm.language = lang } label: {
                                        Text(lang.displayName).padding(.horizontal, 14).padding(.vertical, 7).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .font(NeoTheme.label(11.5))
                                    .foregroundStyle(active ? NeoTheme.surface : NeoTheme.ink)
                                    .background(active ? NeoTheme.ink : NeoTheme.surface)
                                    .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 2))
                                }
                                Spacer()
                            }
                        }
                        NeoPanel(title: t("СИСТЕМА, ПРАВИЛА И НАПОМИНАНИЯ", "SYSTEM, RULES & REMINDERS"), padding: 14) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(t("Запускать CliCla при входе в систему", "Launch CliCla at login"))
                                        .font(NeoTheme.body(12.5))
                                    Spacer()
                                    NeoToggle(
                                        label: t("Запуск при входе", "Launch at login"),
                                        isOn: Binding(get: { vm.launchAtLogin }, set: { vm.setLaunchAtLogin($0) }),
                                        onColor: NeoTheme.phosphor,
                                        offColor: NeoTheme.slate
                                    )
                                }

                                Rectangle().fill(NeoTheme.borderSubtle).frame(height: 1)

                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(t("Пользовательская база правил (rules.json)", "Custom rules database (rules.json)"))
                                            .font(NeoTheme.heading(12.5))
                                        Text(t(
                                            "Откройте правила или создайте шаблон. Встроенные ограничения сохраняются.",
                                            "Open rules or create a template. Built-in safety limits still apply."
                                        ))
                                        .font(NeoTheme.micro(10.5))
                                        .foregroundStyle(NeoTheme.inkMuted)
                                    }
                                    Spacer()
                                    NeoButton(title: t("ОТКРЫТЬ", "OPEN"), variant: .secondary, compact: true) {
                                        vm.exportDefaultRulesAndReveal()
                                    }
                                }

                                if let msg = vm.rulesExportMessage {
                                    Text(msg)
                                        .font(NeoTheme.micro(10.5))
                                        .foregroundStyle(NeoTheme.phosphor)
                                }

                                Rectangle().fill(NeoTheme.borderSubtle).frame(height: 1)

                                HStack {
                                    Text(t("Напоминания об очистке", "Clean Reminders"))
                                        .font(NeoTheme.body(12.5))
                                    Spacer()
                                    Picker("", selection: $vm.reminderCadence) {
                                        Text(t("Выключено", "Off")).tag(CleanReminderCadence.off)
                                        Text(t("Раз в неделю", "Weekly")).tag(CleanReminderCadence.weekly)
                                        Text(t("Раз в 2 недели", "Every 2 Weeks")).tag(CleanReminderCadence.biweekly)
                                        Text(t("Раз в месяц", "Monthly")).tag(CleanReminderCadence.monthly)
                                    }
                                    .labelsHidden()
                                    .frame(maxWidth: 180)
                                }
                            }
                        }
                    case .ai:
                        NeoPanel(title: t("AI-ТРИАЖ СЕРОЙ ЗОНЫ", "GRAY-ZONE AI TRIAGE"), accent: NeoTheme.teal, padding: 14) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(t("Включить AI-классификацию нераспознанных папок", "Enable AI classification for unclassified folders"))
                                        .font(NeoTheme.body(12.5))
                                        .foregroundStyle(NeoTheme.ink)
                                    Spacer()
                                    NeoToggle(label: t("Анализ AI", "AI analysis"), isOn: $vm.aiConfig.isEnabled, onColor: NeoTheme.teal, offColor: NeoTheme.slate)
                                }

                                Rectangle().fill(NeoTheme.borderSubtle).frame(height: 1)

                                HStack(spacing: 12) {
                                    Text(t("Провайдер", "Provider"))
                                        .font(NeoTheme.label(11.5))
                                        .frame(width: 110, alignment: .leading)
                                    Picker("", selection: $vm.aiConfig.provider) {
                                        ForEach(AIProviderKind.allCases) { p in
                                            Text(p.displayName).tag(p)
                                        }
                                    }
                                    .labelsHidden()
                                }

                                fieldRow(t("Адрес API", "Endpoint URL"), text: $vm.aiConfig.endpointURL)
                                    .disabled(vm.aiConfig.provider != .localEndpoint)
                                fieldRow(t("Модель", "Model"), text: $vm.aiConfig.model)
                                secureRow(t("API-ключ", "API Key"), placeholder: t("Не нужен для Ollama/LM Studio", "Not needed for Ollama/LM Studio"), text: $vm.aiConfig.apiKey)

                                HStack {
                                    NeoButton(title: t("Сохранить в Связке ключей", "Save to Keychain"), compact: true) {
                                        do {
                                            try AIKeychain.save(vm.aiConfig)
                                            vm.aiFeedback = t("Ключ сохранён.", "Key saved.")
                                        } catch { vm.aiFeedback = error.localizedDescription }
                                    }
                                    .disabled(vm.aiConfig.apiKey.isEmpty)
                                    NeoButton(title: t("Загрузить", "Load"), compact: true) {
                                        do {
                                            vm.aiConfig.apiKey = try AIKeychain.load(vm.aiConfig.provider)
                                            vm.aiFeedback = t("Ключ загружен.", "Key loaded.")
                                        } catch { vm.aiFeedback = error.localizedDescription }
                                    }
                                    NeoButton(title: t("Забыть ключ", "Forget key"), compact: true) {
                                        do {
                                            try AIKeychain.delete(vm.aiConfig.provider)
                                            vm.aiConfig.apiKey = ""
                                            vm.aiFeedback = t("Ключ удалён.", "Key removed.")
                                        } catch { vm.aiFeedback = error.localizedDescription }
                                    }
                                }
                                Text(t("Без сохранения ключ действует до смены адреса, провайдера или выхода из приложения.",
                                       "Unsaved keys expire on address or provider change, or when you quit."))
                                    .font(NeoTheme.micro(11))
                                HStack {
                                    NeoButton(title: vm.checkingAI ? t("Проверяю…", "Checking…") : t("Проверить связь", "Test connection"),
                                              variant: .secondary, compact: true,
                                              disabled: !vm.aiConfig.isEnabled || vm.checkingAI || vm.isAnalyzingAI) {
                                        Task { await vm.testAIConnection() }
                                    }
                                    Text(t("Тестовый пример без ваших данных. Возможна плата за запрос.",
                                           "Synthetic sample only. Provider charges may apply."))
                                        .font(NeoTheme.micro(11))
                                }
                                if !vm.aiFeedback.isEmpty {
                                    Text(vm.aiFeedback).font(NeoTheme.body(12))
                                }
                            }
                        }
                    case .safety:
                        NeoPanel(title: t("СПИСОК ИСКЛЮЧЕНИЙ", "IGNORE LIST"), badge: "\(vm.ignoredPaths.count)", padding: 14) {
                            if vm.ignoredPaths.isEmpty {
                                Text(t("Исключённых путей нет. Нажмите значок скрытия рядом с любой находкой.", "No ignored paths. Click the hide icon next to any finding."))
                                    .font(NeoTheme.body(12, weight: .regular))
                                    .foregroundStyle(NeoTheme.inkMuted)
                            } else {
                                VStack(spacing: 6) {
                                    ForEach(vm.ignoredPaths, id: \.self) { path in
                                        NeoRowCard {
                                            HStack {
                                                Text(path)
                                                    .font(NeoTheme.micro(11))
                                                    .lineLimit(1)
                                                Spacer()
                                                NeoButton(title: t("ВЕРНУТЬ", "RESTORE"), variant: .secondary, compact: true) {
                                                    vm.restoreIgnoredPath(path)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 5. Hard Safety Guarantees
                        NeoPanel(title: t("ГАРАНТИИ БЕЗОПАСНОСТИ", "SAFETY GUARANTEES"), accent: NeoTheme.phosphor, padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                safetyBullet(
                                    glyph: .shieldCheck,
                                    text: t("Потолок риска для AI: максимум Группа B (никогда не отмечается автоматически).", "LLM Risk Cap: AI verdicts are capped at Group B (never auto-selected).")
                                )
                                safetyBullet(
                                    glyph: .lock,
                                    text: t("Documents, Desktop, Downloads, .ssh, .aws и Keychains никогда не покидают Mac.", "Documents, Desktop, Downloads, .ssh, .aws, and Keychains never leave your Mac.")
                                )
                                safetyBullet(
                                    glyph: .disk,
                                    text: t("При полном совпадении пакета, модели и промпта запрос не нужен.", "Matching batches, models and prompts use the local cache.")
                                )
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 1060)
            }.id(vm.settingsPage)
        }
    }

    private func fieldRow(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(NeoTheme.label(11.5))
                .frame(width: 110, alignment: .leading)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(NeoTheme.body(12))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(NeoTheme.surfaceInset)
                .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
        }
    }

    private func secureRow(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(NeoTheme.label(11.5))
                .frame(width: 110, alignment: .leading)
            SecureField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(NeoTheme.body(12))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(NeoTheme.surfaceInset)
                .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
        }
    }

    private func safetyBullet(glyph: NeoGlyph, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            NeoIcon(glyph: glyph, size: 14, color: NeoTheme.phosphor)
                .padding(.top, 1)
            Text(text)
                .font(NeoTheme.body(11.5, weight: .regular))
                .foregroundStyle(NeoTheme.ink)
        }
    }
}
