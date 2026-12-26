import CliClaCore
import Foundation
import Observation

/// Lives with the app, so switching sections keeps a finished comparison.
@MainActor @Observable
final class SimilarModel {
    private(set) var folder: URL?
    private(set) var result: SimilarScan.Result?
    private(set) var running = false
    private(set) var failed = false
    private(set) var done = 0
    private(set) var total = 0
    private(set) var verifying = false
    private(set) var selected = Set<String>()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var run = 0

    init(result: SimilarScan.Result? = nil) { self.result = result }

    var groups: [SimilarScan.Group] { result?.groups ?? [] }
    var selectedItems: [SimilarScan.Item] { groups.flatMap(\.items).filter { selected.contains($0.id) } }

    func start(_ url: URL) {
        cancel()
        folder = url
        result = nil
        failed = false
        running = true
        done = 0
        total = 0
        verifying = false
        run += 1
        let current = run
        let update: @Sendable (SimilarScan.Stage, Int, Int) -> Void = { [weak self] stage, done, total in
            Task { @MainActor in
                guard let self, self.run == current, self.running else { return }
                // Updates may arrive out of order. The second stage never goes back to the first.
                let second = stage == .verifying
                guard second || !self.verifying else { return }
                self.done = second && !self.verifying ? done : max(self.done, done)
                self.verifying = second
                self.total = total
            }
        }
        task = Task { [weak self] in
            let report: SimilarScan.Result?
            do {
                report = try await SimilarScan.run(url, progress: update)
            } catch { report = nil }
            guard let self, self.run == current, !Task.isCancelled else { return }
            self.result = report
            self.failed = report == nil
            self.running = false
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        run += 1
        running = false
        selected = []
    }

    /// The last unselected file of a group cannot be selected.
    func toggle(_ item: SimilarScan.Item, in group: SimilarScan.Group) {
        if selected.remove(item.id) != nil { return }
        guard group.items.contains(where: { $0.id != item.id && !selected.contains($0.id) }) else { return }
        selected.insert(item.id)
    }

    /// Bulk selection covers verified copies only. Other shots and text versions hold something unique.
    func selectCopies(_ group: SimilarScan.Group) {
        guard !group.copies.isEmpty else { return }
        selected.remove(group.items[0].id)
        selected.formUnion(group.copies)
    }

    /// Everything except the suggested file, similar pictures and text versions included.
    func selectRest(_ group: SimilarScan.Group) {
        selected.remove(group.items[0].id)
        selected.formUnion(group.items.dropFirst().map(\.id))
    }

    func clear() { selected = [] }

    func forget(_ paths: Set<String>) {
        selected.subtract(paths)
        // Read first: evaluating `groups` inside `result?.groups = …` overlaps the write and aborts.
        let left: [SimilarScan.Group] = groups.compactMap { group in
            var rest = group
            rest.items.removeAll { paths.contains($0.id) }
            // The copies were verified against the suggested file. Without it the mark means nothing.
            rest.copies = paths.contains(group.id) ? [] : rest.copies.subtracting(paths)
            return rest.items.count > 1 ? rest : nil
        }
        result?.groups = left
    }
}
