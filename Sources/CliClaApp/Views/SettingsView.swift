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
                NeoSegments(options: [
                    (.general, t("Основные", "General")), (.ai, t("Анализ ИИ", "AI analysis")),
                    (.safety, t("Защита", "Safety")), (.automation, t("Автоматизация", "Automation"))
                ], selection: $vm.settingsPage)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch vm.settingsPage {
                    case .automation: AutomationView(vm: vm)
                    case .general:
                        NeoPanel(title: t("ЯЗЫК ИНТЕРФЕЙСА", "INTERFACE LANGUAGE"), padding: 14) {
                            NeoSegments(options: AppLanguage.allCases.map { ($0, $0.displayName) }, selection: $vm.language)
                        }
                        NeoPanel(title: t("РАЗМЕР ТЕКСТА", "TEXT SIZE"), padding: 14) {
                            NeoSegments(options: [(TextSize.regular, t("Обычный", "Regular")), (.large, t("Крупный", "Large")),
                                                  (.largest, t("Самый крупный", "Largest"))], selection: $vm.textSize)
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
                                        Text(t("Свои правила очистки (для опытных)", "Custom cleanup rules (advanced)"))
                                            .font(NeoTheme.heading(12.5))
                                        Text(t(
                                            "Файл rules.json можно изменить вручную. Встроенная защита продолжит работать.",
                                            "You can edit the rules.json file by hand. Built-in protection still applies."
                                        ))
                                        .font(NeoTheme.micro(10.5))
                                        .foregroundStyle(NeoTheme.inkMuted)
                                    }
                                    Spacer()
                                    NeoButton(title: t("Открыть", "Open"), variant: .secondary, compact: true) {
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
                                    Text(t("Напоминания об очистке", "Cleanup reminders"))
                                        .font(NeoTheme.body(12.5))
                                    Spacer()
                                    NeoSelect(label: t("Напоминания об очистке", "Cleanup reminders"), showsLabel: false, options: [
                                        (.off, t("Выключено", "Off")), (.weekly, t("Раз в неделю", "Weekly")),
                                        (.biweekly, t("Раз в 2 недели", "Every 2 weeks")), (.monthly, t("Раз в месяц", "Monthly"))
                                    ], selection: $vm.reminderCadence)
                                }
                            }
                        }
                    case .ai:
                        NeoPanel(title: t("АНАЛИЗ НЕРАСПОЗНАННЫХ ПАПОК С ИИ", "AI ANALYSIS OF UNRECOGNIZED FOLDERS"), accent: NeoTheme.teal, padding: 14) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(t("Разрешить ИИ подсказывать, что это за папки", "Let AI suggest what these folders are"))
                                        .font(NeoTheme.body(12.5))
                                        .foregroundStyle(NeoTheme.ink)
                                    Spacer()
                                    NeoToggle(label: t("Анализ ИИ", "AI analysis"), isOn: $vm.aiConfig.isEnabled, onColor: NeoTheme.teal, offColor: NeoTheme.slate)
                                }

                                Rectangle().fill(NeoTheme.borderSubtle).frame(height: 1)

                                HStack(spacing: 12) {
                                    Text(t("Сервис ИИ", "AI service"))
                                        .font(NeoTheme.label(11.5))
                                        .frame(width: 110, alignment: .leading)
                                    NeoSelect(label: t("Сервис ИИ", "AI service"), showsLabel: false,
                                              options: AIProviderKind.allCases.map { ($0, $0.displayName) },
                                              selection: $vm.aiConfig.provider)
                                }

                                fieldRow(t("Адрес сервиса", "Service address"), text: $vm.aiConfig.endpointURL)
                                    .disabled(vm.aiConfig.provider != .localEndpoint)
                                fieldRow(t("Модель", "Model"), text: $vm.aiConfig.model)
                                secureRow(t("Ключ доступа (API)", "API key"), placeholder: vm.aiConfig.provider == .localEndpoint
                                          ? t("Не нужен для Ollama/LM Studio", "Not needed for Ollama/LM Studio")
                                          : t("Вставьте ключ из личного кабинета сервиса", "Paste the key from your AI service account"), text: $vm.aiConfig.apiKey)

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
                                Text(t("Без сохранения ключ действует до смены сервиса или выхода из приложения.",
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
                                Text(t("Здесь появятся папки, которые вы попросили не трогать. Нажмите значок перечёркнутого глаза рядом с объектом.", "No ignored paths. Click the hide icon next to any finding."))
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
                                                NeoButton(title: t("Вернуть", "Restore"), variant: .secondary, compact: true) {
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
                                    text: t("ИИ только подсказывает. Он не может отметить или удалить файл.", "AI only gives hints. It cannot mark or remove a file.")
                                )
                                safetyBullet(
                                    glyph: .lock,
                                    text: t("Сведения о «Документах», «Рабочем столе», «Загрузках», ключах и паролях не отправляются в ИИ.", "Information about Documents, Desktop, Downloads, keys and passwords is never sent to AI.")
                                )
                                safetyBullet(
                                    glyph: .disk,
                                    text: t("Прежний ответ ИИ хранится на Mac: тот же вопрос не отправляется дважды.", "AI answers are kept on this Mac, so the same question is not sent twice.")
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
