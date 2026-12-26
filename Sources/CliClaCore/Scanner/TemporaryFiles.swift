import Foundation

/// Large leftovers in `/private/tmp` and the user's own temporary folder. macOS clears them only now and then.
/// Untouched parts are offered for review; the rest is shown so that its size is not a mystery.
enum TemporaryFiles {
    static let idle: TimeInterval = 7 * 24 * 3600
    static let smallestOffer: Int64 = 10 * 1024 * 1024
    static let smallestRemainder: Int64 = 100 * 1024 * 1024
    private static let levels = 5
    private static let maxRoots = 4000

    static var defaultRoots: [String] {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let count = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard count > 0, count <= buffer.count,
              var path = buffer.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }),
              path.hasPrefix("/var/folders/") else { return ["/private/tmp"] }
        while path.count > 1, path.last == "/" { path.removeLast() }
        return ["/private/tmp", "/private" + path]
    }

    static func findings(roots: [String] = defaultRoots, scanner: DiskScanner, now: Date = Date(),
                         token: ScanCancellationToken? = nil) -> [Finding] {
        let roots = roots.filter(CacheCatalog.isDirectory)
        var folders = roots, frontier = roots
        for _ in 1..<levels {
            var next: [String] = []
            for parent in frontier where token?.isCancelled != true && folders.count + next.count < maxRoots {
                next += ((try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? [])
                    .map { parent + "/" + $0 }.filter { isOwn($0, directory: true) }
            }
            next = Array(next.prefix(maxRoots - folders.count))
            folders += next
            frontier = next
        }
        let stats = scanner.scanRoots(folders, options: .init(minTopLevelBytes: smallestOffer), cancellationToken: token)
        guard token?.isCancelled != true else { return [] }
        let children = Dictionary(grouping: stats.nodes.filter { $0.allocatedBytes >= smallestOffer }) {
            ($0.path as NSString).deletingLastPathComponent
        }
        /// Unpacking, `cp -p` and a move keep the old dates inside. The date of the item itself tells when it arrived.
        func lastUse(_ node: ScannedNode) -> Date {
            var st = stat()
            guard lstat(node.path, &st) == 0 else { return now }
            return max(node.newestChange ?? node.lastModified, Date(timeIntervalSince1970: Double(st.st_ctimespec.tv_sec)))
        }
        func isIdle(_ node: ScannedNode) -> Bool { now.timeIntervalSince(lastUse(node)) >= idle }
        func isClean(_ node: ScannedNode) -> Bool {
            ContentPolicy.refusal(node, source: .deterministicRule, home: NSHomeDirectory()) == nil
        }
        var found: [Finding] = []
        /// Returns the bytes offered. A folder that is still in use or holds something valuable is offered in parts.
        func offer(_ node: ScannedNode) -> Int64 {
            guard isOwn(node.path, directory: node.isDirectory) else { return 0 }
            guard isIdle(node), isClean(node) else {
                return (children[node.path] ?? []).reduce(0) { $0 + offer($1) }
            }
            var item = Finding(
                path: node.path, displayName: "Временные файлы · " + node.name, category: "Временные файлы",
                estimatedBytes: node.allocatedBytes, isApproximateSize: node.hasHardlinksDeduplicated,
                risk: .review, source: .deterministicRule,
                explanation: "Лежит во временной папке и не менялось больше недели.",
                consequence: "Проверьте, что программа, создавшая файлы, закончила работу.",
                action: .moveToTrash
            ).matchingSnapshot(node.scannedIdentity)
            let days = Freshness.days(since: lastUse(node), now: now)
            item.freshness = Freshness(days >= Freshness.recentDays ? .outdated : .unsure, "Не менялось \(days) дн.")
            found.append(item)
            return node.allocatedBytes
        }
        for root in roots {
            for node in children[root] ?? [] where isOwn(node.path, directory: node.isDirectory) {
                let rest = node.allocatedBytes - offer(node)
                guard rest >= smallestRemainder else { continue }
                found.append(Finding(
                    path: node.path, displayName: "Временные файлы · " + node.name, category: "Временные файлы",
                    estimatedBytes: rest, isApproximateSize: true, risk: .personal, source: .deterministicRule,
                    explanation: isIdle(node) ? "Внутри есть базы, ключи или репозитории."
                        : "Часть файлов менялась за последнюю неделю, внутри могут быть базы, ключи или репозитории.",
                    consequence: "Закончите работу в программе, которая их создала, и повторите проверку.",
                    action: .moveToTrash, isBlockedBySafety: true))
            }
        }
        return found
    }

    private static func isOwn(_ path: String, directory: Bool) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_uid == getuid() && st.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG)
    }
}
