import Foundation

/// Whether an item is still needed. A hint for the user and for "Select all", never a permission to remove.
public struct Freshness: Codable, Sendable, Equatable, Hashable {
    public enum State: String, Codable, Sendable { case current, outdated, unsure }
    public var state: State
    public var reason: String

    public init(_ state: State, _ reason: String) {
        self.state = state
        self.reason = reason
    }

    static let recentDays = 14
    static let oldDays = 60

    static func days(since date: Date, now: Date) -> Int { max(0, Int(now.timeIntervalSince(date) / 86_400)) }

    /// Age alone: recent use is a good sign, long silence is a reason, anything between is a doubt.
    static func byAge(_ date: Date, now: Date) -> Freshness {
        let days = days(since: date, now: now)
        if days == 0 { return Freshness(.current, "Менялось за последние сутки.") }
        if days < recentDays { return Freshness(.current, "Менялось \(days) дн. назад.") }
        return Freshness(days >= oldDays ? .outdated : .unsure, "Не менялось \(days) дн.")
    }
}

/// `tool-1.93.2.tar` is version 1.93.2 of `tool-*.tar`. Dates are not versions: dated copies are often backups.
struct VersionedName: Equatable {
    let family: String
    let version: [Int]
    let label: String

    init?(_ name: String) {
        var rest = Substring(name)
        if let hash = rest.prefixMatch(of: /[0-9a-f]{12,64}[-_]/) { rest = rest[hash.range.upperBound...] }
        guard let match = rest.firstMatch(of: /[0-9]+(?:\.[0-9]+){1,3}/) else { return nil }
        if match.range.lowerBound > rest.startIndex,
           rest[rest.index(before: match.range.lowerBound)] == "." { return nil }
        let after = rest[match.range.upperBound...]
        if after.first?.isNumber == true || (after.first == "." && after.dropFirst().first?.isNumber == true) { return nil }
        let texts = match.0.split(separator: "."), parts = texts.compactMap { Int($0) }
        guard parts.count == texts.count else { return nil }
        if parts.count == 3 {
            if parts[0] >= 1900 || parts[2] >= 1900 { return nil }
            // 25.12.10 and 10.12.25: two digits everywhere and a possible month in the middle.
            if texts.allSatisfy({ $0.count == 2 }), (1...12).contains(parts[1]),
               (1...31).contains(parts[0]) || (1...31).contains(parts[2]) { return nil }
        }
        family = (rest[..<match.range.lowerBound] + "\u{0}" + after).lowercased()
        version = parts
        label = String(match.0)
    }

    static func isOlder(_ a: [Int], _ b: [Int]) -> Bool {
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0, y = index < b.count ? b[index] : 0
            if x != y { return x < y }
        }
        return false
    }
}

/// Neighbours in one folder: which of them have a newer version lying next to them.
struct VersionFamilies {
    struct Newer { let label: String, name: String }
    /// Name of the item → the newest version next to it.
    private(set) var older: [String: Newer] = [:]
    private(set) var newest = Set<String>()

    /// Files and folders are never compared with each other.
    init(_ names: [(name: String, isDirectory: Bool)]) {
        let parsed = names.compactMap { item in VersionedName(item.name).map { (item, $0) } }
        for group in Dictionary(grouping: parsed, by: { "\($0.0.isDirectory)\($0.1.family)" }).values where group.count > 1 {
            guard let top = group.max(by: { VersionedName.isOlder($0.1.version, $1.1.version) }) else { continue }
            for (item, version) in group {
                if VersionedName.isOlder(version.version, top.1.version) { older[item.name] = Newer(label: top.1.label, name: top.0.name) }
                else { newest.insert(item.name) }
            }
        }
    }
}
