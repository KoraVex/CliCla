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
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Локальные AI-модели (поштучно)", "Local AI Models (Per Model)"))
                            .font(.headline)
                        Text(t(
                            "Показывает каждую модель Ollama, LM Studio и HuggingFace отдельно. Модели Ollama удаляются через `ollama rm`.",
                            "Lists each Ollama, LM Studio, and HuggingFace model individually. Ollama models are removed via `ollama rm`."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await vm.scanLocalAIModels() }
                    } label: {
                        Label(
                            vm.isScanningAIModels ? t("Сканирую...", "Scanning...") : t("Обновить", "Refresh"),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScanningAIModels)
                }

                HStack {
                    Picker(t("Рантайм", "Runtime"), selection: $selectedRuntime) {
                        Text(t("Все", "All")).tag(Optional<LocalAIRuntime>.none)
                        ForEach(LocalAIRuntime.allCases) { rt in
                            Text(rt.rawValue).tag(Optional(rt))
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)

                    Spacer()

                    Text("\(items.count) • \(ByteFormat.string(totalBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)

            Divider()

            if items.isEmpty && !vm.isScanningAIModels {
                ContentUnavailableView(
                    t("Локальных AI-моделей не найдено", "No Local AI Models Found"),
                    systemImage: "cpu",
                    description: Text(t(
                        "Сканируются ~/.ollama/models, ~/.lmstudio/models и ~/.cache/huggingface/hub.",
                        "Scans ~/.ollama/models, ~/.lmstudio/models, and ~/.cache/huggingface/hub."
                    ))
                )
            } else {
                List(items) { model in
                    HStack(spacing: 12) {
                        Image(systemName: "cpu.fill")
                            .font(.title3)
                            .foregroundStyle(.indigo)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(model.name)
                                    .font(.headline)
                                Text(model.runtime.rawValue)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.indigo.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.indigo)
                            }
                            Text(model.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text(ByteFormat.string(model.allocatedBytes))
                            .font(.headline.monospacedDigit())

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.borderless)

                        Button(role: .destructive) {
                            modelPendingRemoval = model
                        } label: {
                            Label(
                                vm.isDryRun ? "Dry-Run" : (model.ollamaModelTag != nil ? "ollama rm" : t("В Корзину", "Trash")),
                                systemImage: "trash"
                            )
                            .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.isDryRun ? .blue : .red)
                        .disabled(vm.isCleaning)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(t("AI-модели", "AI Models"))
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
                    vm.isDryRun ? "Dry-Run" : t("Удалить (\(ByteFormat.string(model.allocatedBytes)))", "Remove (\(ByteFormat.string(model.allocatedBytes)))"),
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
}
