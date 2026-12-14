import SwiftUI
import CliClaCore

struct DashboardView: View {
    @Bindable var vm: CleanerViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection

                if let report = vm.report {
                    if !report.fullDiskAccessGranted {
                        fdaWarningBanner
                    }

                    metricsGrid(report.metrics, report: report)
                    systemQuickActionsBar(report)
                    storageBarCard(report)
                    summaryGroupsSection(report)
                } else {
                    emptyStateCard
                }

                if !vm.lastCleanupResults.isEmpty {
                    cleanupResultsCard
                }
            }
            .padding(24)
        }
        .navigationTitle(L10n.t("CliCla — Обзор диска", "CliCla — Disk Overview", lang: vm.language))
    }

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: vm.language)
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("Умный аудит macOS", "Smart macOS Disk Audit"))
                    .font(.title2.bold())
                Text(vm.statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let report = vm.report, report.safeReclaimableBytes > 0 {
                Button {
                    vm.triggerQuickSafeClean()
                } label: {
                    Label(
                        vm.isDryRun
                            ? t("Dry-Run: Группа A", "Dry-Run: Group A")
                            : t("Очистить A (\(ByteFormat.string(report.safeReclaimableBytes, approximate: true)))", "Clean Safe (\(ByteFormat.string(report.safeReclaimableBytes, approximate: true)))"),
                        systemImage: "sparkles"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(vm.isDryRun ? .blue : .green)
                .controlSize(.large)
                .disabled(vm.isCleaning || vm.isScanning)
            }
            if vm.isScanning {
                Button(role: .cancel) {
                    vm.cancelActiveScan()
                } label: {
                    Label(t("Отмена", "Cancel"), systemImage: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            Button {
                Task { await vm.runScan() }
            } label: {
                Label(
                    vm.isScanning
                        ? t("Сканирование...", "Scanning...")
                        : t("Сканировать диск", "Scan Disk"),
                    systemImage: "magnifyingglass"
                )
                    .frame(minWidth: 150)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(vm.isScanning)
        }
    }

    private var fdaWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("Нет доступа к диску (Full Disk Access)", "Full Disk Access Not Granted"))
                    .font(.headline)
                Text(t(
                    "Без FDA macOS скрывает часть системных кэшей, Safari, Mail и Корзину.",
                    "Without FDA, macOS hides some system caches, Safari, Mail, and Trash."
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(t("Открыть настройки", "Open Settings")) {
                vm.openFullDiskAccessSettings()
            }
            .buttonStyle(.bordered)
        }
        .padding(14)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    private func metricsGrid(_ m: DiskMetrics, report: ScanReport) -> some View {
        HStack(spacing: 14) {
            metricCard(
                title: L10n.t("Физически занято", "Physically Used", lang: vm.language),
                value: ByteFormat.string(m.physicallyUsedBytes),
                subtitle: "\(L10n.t("из", "of", lang: vm.language)) \(ByteFormat.string(m.totalBytes)) (\(L10n.t("свободно", "free", lang: vm.language)) \(ByteFormat.string(m.availableBytes)))",
                color: .blue,
                icon: "internaldrive.fill"
            )
            metricCard(
                title: L10n.t("Снимки и Purgeable", "Snapshots & Purgeable", lang: vm.language),
                value: ByteFormat.string(m.purgeableBytes),
                subtitle: "\(L10n.t("Снимков Time Machine", "Time Machine snapshots", lang: vm.language)): \(m.localSnapshots.count)",
                color: .purple,
                icon: "clock.badge.questionmark"
            )
            metricCard(
                title: L10n.t("Потенциал очистки", "Reclaimable Space", lang: vm.language),
                value: ByteFormat.string(report.totalReclaimableBytes, approximate: true),
                subtitle: "\(L10n.t("Безопасно (A)", "Safe (A)", lang: vm.language)): \(ByteFormat.string(report.safeReclaimableBytes, approximate: true))",
                color: .green,
                icon: "sparkles"
            )
        }
    }

    private func metricCard(title: String, value: String, subtitle: String, color: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title.bold().monospacedDigit())
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func systemQuickActionsBar(_ report: ScanReport) -> some View {
        HStack(spacing: 12) {
            if !report.metrics.localSnapshots.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.2.circlepath")
                        .foregroundStyle(.purple)
                    Text(t(
                        "Локальные снимки Time Machine: \(report.metrics.localSnapshots.count) шт.",
                        "Time Machine local snapshots: \(report.metrics.localSnapshots.count)"
                    ))
                    .font(.caption)
                    Button(vm.isDryRun ? t("Dry-Run: проредить", "Dry-Run: Thin") : t("Проредить снимки", "Thin Snapshots")) {
                        Task { await vm.thinTimeMachineSnapshots() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.isCleaning)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                Text("\(t("Корзина", "Trash")): \(ByteFormat.string(vm.trashSizeBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(t("Открыть Корзину", "Open Trash")) {
                    vm.revealTrash()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func storageBarCard(_ report: ScanReport) -> some View {
        let total = max(Int64(1), report.metrics.totalBytes)
        let safeBytes = report.safeReclaimableBytes
        let reviewBytes = vm.findings(for: .review).reduce(Int64(0)) { $0 + $1.estimatedBytes }
        let grayBytes = report.grayZoneNodes.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let purgeable = report.metrics.purgeableBytes
        let freeBytes = report.metrics.availableBytes
        let otherUsed = max(Int64(0), report.metrics.physicallyUsedBytes - safeBytes - reviewBytes - grayBytes)

        let segments: [(label: String, bytes: Int64, color: Color)] = [
            (t("Система и файлы", "System & Files"), otherUsed, .secondary.opacity(0.55)),
            (t("Серая зона", "Gray Zone"), grayBytes, .indigo),
            (t("Проверить (B)", "Review (B)"), reviewBytes, .orange),
            (t("Безопасно (A)", "Safe (A)"), safeBytes, .green),
            ("Purgeable", purgeable, .purple),
            (t("Свободно", "Free"), freeBytes, .gray.opacity(0.18))
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("\(t("Карта диска", "Storage Map")) (\(ByteFormat.string(total)))")
                .font(.headline)

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        let frac = max(0, Double(seg.bytes) / Double(total))
                        if frac > 0.004 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(seg.color)
                                .frame(width: max(4, geo.size.width * frac - 2))
                                .help("\(seg.label): \(ByteFormat.string(seg.bytes))")
                        }
                    }
                }
            }
            .frame(height: 18)

            HStack(spacing: 14) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(seg.color)
                            .frame(width: 8, height: 8)
                        Text("\(seg.label): \(ByteFormat.string(seg.bytes))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .lineLimit(1)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func summaryGroupsSection(_ report: ScanReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Разбивка по уровням риска", "Breakdown by Risk Level"))
                .font(.headline)

            ForEach(RiskLevel.allCases, id: \.self) { risk in
                let items = vm.findings(for: risk)
                let total = items.reduce(Int64(0)) { $0 + $1.estimatedBytes }
                Button {
                    switch risk {
                    case .safe: vm.selectedSection = .safe
                    case .review: vm.selectedSection = .review
                    case .personal: vm.selectedSection = .personal
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.riskTitle(risk, lang: vm.language))
                                .font(.headline)
                            Text("\(items.count) \(t("объектов", "items"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ByteFormat.string(total, approximate: true))
                            .font(.headline.monospacedDigit())
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }

            if !report.grayZoneNodes.isEmpty {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t(
                            "Серая зона: \(report.grayZoneNodes.count) нераспознанных папок (≥ 50 МБ)",
                            "Gray Zone: \(report.grayZoneNodes.count) unclassified folders (≥ 50 MB)"
                        ))
                            .font(.subheadline.weight(.semibold))
                        Text(t(
                            "Можно посмотреть точный анонимизированный JSON и запустить AI-триаж.",
                            "Inspect the exact sanitized JSON payload and run optional AI triage."
                        ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Payload Inspector") {
                        vm.showPayloadInspector = true
                    }
                    .buttonStyle(.bordered)
                    Button(t("Перейти", "Open")) {
                        vm.selectedSection = .grayZone
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(14)
                .background(.indigo.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.checkmark")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(t("Нажмите «Сканировать диск» для аудита", "Click \"Scan Disk\" to Start Audit"))
                .font(.headline)
            Text(t(
                "CliCla использует параллельный обход getattrlistbulk, проверяет открытые процессы, .git-репозитории и детерминированные правила (0 токенов).",
                "CliCla uses parallel getattrlistbulk scanning, checks open processes, .git repositories, and deterministic rules (0 tokens)."
            ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var cleanupResultsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("Результаты последнего запуска", "Last Cleanup Results"))
                .font(.headline)
            ForEach(vm.lastCleanupResults) { r in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: r.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(r.succeeded ? .green : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.message)
                            .font(.subheadline)
                        Text(r.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(ByteFormat.string(r.estimatedBytes))
                        .font(.caption.monospacedDigit())
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
