import SwiftUI
import CliClaCore

struct CleanupRequest: Identifiable {
    enum Method: CaseIterable {
        case permanent, command, trash

        init(_ action: ActionKind) {
            switch action {
            case .directUnlink: self = .permanent
            case .nativeCommand: self = .command
            case .moveToTrash, .launchdBootoutAndTrash: self = .trash
            }
        }
    }

    let id = UUID()
    let items: [Finding]

    var sections: [(method: Method, items: [Finding])] {
        let groups = Dictionary(grouping: items) { Method($0.action) }
        return Method.allCases.compactMap { method in
            groups[method].map { (method, $0) }
        }
    }
}

struct CleanupConfirmationSheet: View {
    let request: CleanupRequest
    let language: AppLanguage
    let cancel: () -> Void
    let confirm: () -> Void

    private func t(_ ru: String, _ en: String) -> String {
        L10n.t(ru, en, lang: language)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                NeoIcon(glyph: .disk, size: 23, color: .black)
                    .frame(width: 42, height: 42)
                    .outlined(NeoTheme.yellow, depth: 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Подтвердите очистку", "Confirm cleanup")).font(NeoTheme.display(22))
                    Text(t("Выбрано: \(request.items.count)", "Selected: \(request.items.count)"))
                        .font(NeoTheme.body()).foregroundStyle(NeoTheme.inkMuted)
                }
                Spacer()
                let bytes = request.items.estimatedFootprint
                if bytes > 0 {
                    Text(ByteFormat.string(bytes, approximate: true))
                        .font(NeoTheme.heading(17).monospacedDigit())
                }
            }
            .padding(20)

            Text(t("Указан объём объектов или оценка утилиты. Корзина занимает место до её очистки. Общие блоки APFS и фоновая запись влияют на результат.",
                   "Item size or utility estimate. Trash uses space until emptied. Shared APFS blocks and background writes affect the result."))
                .font(NeoTheme.body(12)).foregroundStyle(NeoTheme.inkMuted)
                .padding(.horizontal, 20)
            ViewThatFits(in: .vertical) {
                sectionList.fixedSize(horizontal: false, vertical: true)
                ScrollView { sectionList }
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Spacer()
                NeoButton(title: t("Отмена", "Cancel"), action: cancel)
                    .keyboardShortcut(.cancelAction)
                NeoButton(title: t("Очистить", "Clean up"), variant: .danger, action: confirm)
            }
            .padding(20)
        }
        .frame(width: 520)
        .foregroundStyle(NeoTheme.ink)
        .background(NeoTheme.surface)
        .presentationBackground(NeoTheme.surface)
    }

    private var sectionList: some View {
        VStack(spacing: 14) {
            ForEach(request.sections, id: \.method) { section in
                VStack(spacing: 0) {
                    header(section.method, count: section.items.count)
                    ForEach(section.items) { item in
                        Rectangle().fill(NeoTheme.borderSubtle).frame(height: 1)
                        row(item)
                    }
                }
                .outlined(NeoTheme.surface, depth: 3)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
    }

    private func header(_ method: CleanupRequest.Method, count: Int) -> some View {
        let style: (NeoGlyph, String, Color) = switch method {
        case .permanent: (.warning, t("Удалить безвозвратно", "Delete permanently"), NeoTheme.peach)
        case .command: (.terminal, count == 1 ? t("Выполнить команду", "Run command")
                                            : t("Выполнить команды", "Run commands"), NeoTheme.lilac)
        case .trash: (.trash, t("Переместить в Корзину", "Move to Trash"), NeoTheme.mint)
        }
        return HStack(spacing: 8) {
            NeoIcon(glyph: style.0, size: 14, color: .black)
            Text(style.1).font(NeoTheme.heading(14))
            Spacer()
            Text("\(count)").font(NeoTheme.heading(14).monospacedDigit())
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(style.2)
    }

    private func row(_ item: Finding) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(item.displayName).font(NeoTheme.body())
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if item.estimatedBytes > 0 {
                    Text(ByteFormat.string(item.estimatedBytes, approximate: item.isApproximateSize))
                        .font(NeoTheme.micro(12)).fixedSize()
                }
            }
            switch item.action {
            case .nativeCommand(_, _, let display):
                Text(verbatim: display).font(NeoTheme.micro(12)).foregroundStyle(NeoTheme.inkMuted)
            case .launchdBootoutAndTrash(let label, _):
                Text(t("Остановить агент \(label)", "Stop agent \(label)"))
                    .font(NeoTheme.micro(12)).foregroundStyle(NeoTheme.inkMuted)
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9)
        .help(item.path)
    }
}
