import SwiftUI
import AppKit
import CliClaCore

struct AIModelsView: View {
    @Bindable var vm: CleanerViewModel
    @State private var selectedRuntime: LocalAIRuntime? = nil
    @State private var modelPendingRemoval: LocalAIModelRecord?

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var filteredModels: [LocalAIModelRecord] {
        vm.localAIModels.filter { m in
            if let rt = selectedRuntime, m.runtime != rt { return false }
            return true
        }
    }

    var body: some View {
        let items = filteredModels
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        VStack(spacing: 0) {
            NeoPageHeader(
                glyph: .chip,
                title: t("Локальные AI-модели", "Local AI Models"),
                subtitle: t(
                    "Модели Ollama, LM Studio и HuggingFace поштучно. Ollama удаляется через `ollama rm`.",
                    "Ollama, LM Studio, and HuggingFace models individually. Ollama uses `ollama rm`."
                ),
                metric: items.isEmpty ? nil : "\(items.count) · \(ByteFormat.string(totalBytes))",
                accent: NeoTheme.teal
            ) {
                NeoButton(
                    title: vm.isScanningAIModels ? t("СКАН...", "SCAN...") : t("Обновить", "Refresh"),
                    icon: .refresh,
                    variant: .primary,
                    compact: true,
                    disabled: vm.isScanningAIModels
                ) {
                    Task { await vm.scanLocalAIModels() }
                }
            }

            // Custom Neo Runtime Tabs
            HStack(spacing: 6) {
                runtimeTab(label: t("ВСЕ", "ALL"), value: nil)
                ForEach(LocalAIRuntime.allCases) { rt in
                    runtimeTab(label: rt.rawValue.uppercased(), value: rt)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(NeoTheme.surfaceInset)
            .overlay(
                VStack {
                    Spacer()
                    Rectangle().fill(NeoTheme.border).frame(height: 1.5)
                }
            )

            if items.isEmpty && vm.isScanningAIModels {
                ProgressView(t("Поиск…", "Searching…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                NeoEmptyState(
                    glyph: .chip,
                    title: t("Локальных AI-моделей не найдено", "No Local AI Models Found"),
                    description: t(
                        "Сканируются ~/.ollama/models, ~/.lmstudio/models и ~/.cache/huggingface/hub.",
                        "Scans ~/.ollama/models, ~/.lmstudio/models, and ~/.cache/huggingface/hub."
                    )
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { model in
                            NeoRowCard(accentBar: NeoTheme.teal) {
                                HStack(spacing: 12) {
                                    NeoIcon(glyph: .chip, size: 17, color: NeoTheme.teal)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(model.name)
                                                .font(NeoTheme.heading(13))
                                                .foregroundStyle(NeoTheme.ink)
                                            NeoTag(text: model.runtime.rawValue, color: NeoTheme.teal)
                                        }
                                        Text(model.path)
                                            .font(NeoTheme.micro(11))
                                            .foregroundStyle(NeoTheme.inkMuted)
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                    }

                                    Spacer()

                                    Text(ByteFormat.string(model.allocatedBytes))
                                        .font(NeoTheme.heading(13.5).monospacedDigit())
                                        .foregroundStyle(NeoTheme.ink)

                                    NeoButton(title: "", icon: .folder, variant: .secondary, compact: true) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.path)])
                                    }
                                    .help(t("Показать в Finder", "Reveal in Finder"))

                                    NeoButton(
                                        title: (model.ollamaModelTag != nil ? "OLLAMA RM" : t("УДАЛИТЬ", "TRASH")),
                                        icon: .trash,
                                        variant: .danger,
                                        compact: true,
                                        disabled: vm.isCleaning
                                    ) {
                                        modelPendingRemoval = model
                                    }
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .task {
            if vm.localAIModels.isEmpty {
                await vm.scanLocalAIModels()
            }
        }
        .alert(t("Удалить локальную AI-модель?", "Remove local AI model?"), isPresented: Binding(
            get: { modelPendingRemoval != nil },
            set: { if !$0 { modelPendingRemoval = nil } }
        )) {
            Button(t("Отмена", "Cancel"), role: .cancel) { modelPendingRemoval = nil }
            if let model = modelPendingRemoval {
                Button(
                    t("Удалить (\(ByteFormat.string(model.allocatedBytes)))", "Remove (\(ByteFormat.string(model.allocatedBytes)))"),
                    role: .destructive
                ) {
                    Task {
                        await vm.removeLocalAIModel(model)
                        modelPendingRemoval = nil
                    }
                }
            }
        } message: {
            if let model = modelPendingRemoval {
                Text(t(
                    model.ollamaModelTag != nil
                        ? "Будет выполнена штатная команда `ollama rm \(model.name)`."
                        : "Модель \(model.name) будет перенесена в Корзину.",
                    model.ollamaModelTag != nil
                        ? "Will run native command `ollama rm \(model.name)`."
                        : "Model \(model.name) will be moved to Trash."
                ))
            }
        }
    }

    private func runtimeTab(label: String, value: LocalAIRuntime?) -> some View {
        let active = selectedRuntime == value
        return Button(label) {
            selectedRuntime = value
        }
        .buttonStyle(.plain)
        .font(NeoTheme.label(11))
        .foregroundStyle(active ? NeoTheme.surface : NeoTheme.ink)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(active ? NeoTheme.ink : NeoTheme.surface)
        .overlay(Rectangle().strokeBorder(NeoTheme.border, lineWidth: 1.5))
    }
}
