import Foundation

/// Strictly sanitizes gray-zone paths before any cloud AI call.
/// Produces a single byte-exact UTF-8 JSON string that is BOTH displayed in
/// Payload Inspector AND sent verbatim to the AI provider.
public struct PrivacySanitizer: Sendable {
    public let homeDirectory: String

    /// Relative prefixes under `~` that are NEVER allowed to leave the device.
    public static let blockedHomePrefixes: [String] = [
        "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music",
        ".ssh", ".gnupg", ".aws", ".kube", ".docker/config.json",
        "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Cookies",
        "Library/Safari", "Library/Passwords", "Library/Application Support/MobileSync"
    ]

    /// System/cache roots where exact path structure is safe to send (after PII redaction).
    public static let allowedVerbatimPrefixes: [String] = [
        "~/Library/Caches/",
        "~/Library/Application Support/",
        "~/Library/Developer/",
        "~/Library/Arduino15/",
        "~/Library/Containers/",
        "~/Library/Group Containers/",
        "~/.cache/",
        "/opt/",
        "/usr/local/"
    ]

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    public func buildPayload(
        nodes: [ScannedNode],
        contextsByPath: [String: EnrichmentContext] = [:],
        maxItems: Int = 35
    ) -> SanitizedPayload {
        var items: [SanitizedGrayZoneItem] = []
        var originalPathById: [String: String] = [:]
        var blockedCount = 0
        var redactedSegments = 0

        let now = Date()

        for node in nodes {
            if items.count >= maxItems { break }

            let ctx = contextsByPath[node.path] ?? .empty
            let evidence = LocalEvidence(node, context: ctx, now: now)
            if isBlocked(path: node.path) || evidence.protected {
                blockedCount += 1
                continue
            }

            let (sanitized, redactions) = sanitizePath(node.path)
            redactedSegments += redactions

            let itemId = String(format: "gz_%03d", items.count + 1)
            originalPathById[itemId] = node.path

            let safeChildren = node.topChildrenNames.prefix(8).map { name in
                let (value, hidden) = redactSegment(name)
                if hidden { redactedSegments += 1 }
                return value
            }
            let daysOld = max(0, Int(now.timeIntervalSince(node.lastModified) / 86400.0))

            items.append(
                SanitizedGrayZoneItem(
                    itemId: itemId,
                    sanitizedPath: sanitized,
                    sizeMB: max(1, Int(node.allocatedBytes / (1024 * 1024))),
                    fileCount: node.fileCount,
                    daysSinceModified: daysOld,
                    topChildren: safeChildren,
                    isOpenByProcess: !ctx.openByProcesses.isEmpty,
                    hasGitRepo: ctx.hasGitRepo,
                    reproducible: evidence.reproducible,
                    inCacheTree: evidence.inCacheTree,
                    recentlyModified: evidence.recentlyModified
                )
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let jsonData = (try? encoder.encode(items)) ?? Data("[]".utf8)
        let exactJSON = String(data: jsonData, encoding: .utf8) ?? "[]"

        return SanitizedPayload(
            items: items,
            originalPathById: originalPathById,
            blockedPathsCount: blockedCount,
            redactedSegmentsCount: redactedSegments,
            exactJSONString: exactJSON
        )
    }

    public func isBlocked(path: String) -> Bool {
        guard !path.utf8.contains(0), !path.split(separator: "/").contains("..") else { return true }
        let url = URL(fileURLWithPath: path)
        for candidate in [path, url.standardized.path, url.resolvingSymlinksInPath().path] {
            let normalized = replaceHomeWithTilde(candidate).lowercased()
            for prefix in Self.blockedHomePrefixes {
                let blocked = "~/" + prefix.lowercased()
                if normalized == blocked || normalized.hasPrefix(blocked + "/") { return true }
            }
        }
        return false
    }

    public func sanitizePath(_ rawPath: String) -> (String, Int) {
        let tildePath = replaceHomeWithTilde(rawPath)
        var redactions = 0

        let isAllowedVerbatim = Self.allowedVerbatimPrefixes.contains { tildePath.hasPrefix($0) }
        if isAllowedVerbatim {
            let parts = tildePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let cleaned = parts.map { segment -> String in
                let (r, didRedact) = redactSegment(segment)
                if didRedact { redactions += 1 }
                return r
            }
            return (cleaned.joined(separator: "/"), redactions)
        }

        // Custom directory outside standard system/cache roots:
        // anonymize intermediate project names, keep only well-known leaf or dot-dir structure.
        let parts = tildePath.split(separator: "/").map(String.init)
        guard parts.count >= 2 else {
            return ("<USER_DIR>", 1)
        }

        let leaf = parts.last ?? ""
        let (safeLeaf, leafRedacted) = redactSegment(leaf)
        if leafRedacted { redactions += 1 }

        // Top-level dotfile folders like ~/.lima-home-vpn or ~/actions-runner: keep dot-prefix category only
        if parts.count == 2 && parts[0] == "~" {
            if leaf.hasPrefix(".") {
                return ("~/\(safeLeaf)", redactions)
            }
            redactions += 1
            return ("~/<USER_DIR>/\(safeLeaf)", redactions)
        }

        redactions += 1
        return ("<PROJECT_DIR>/\(safeLeaf)", redactions)
    }

    private func replaceHomeWithTilde(_ path: String) -> String {
        if path == homeDirectory { return "~" }
        if path.hasPrefix(homeDirectory + "/") {
            return "~" + path.dropFirst(homeDirectory.count)
        }
        // Also redact any other /Users/<someone>/ prefix
        if path.hasPrefix("/Users/") {
            let rest = path.dropFirst("/Users/".count)
            if let slashIdx = rest.firstIndex(of: "/") {
                return "~" + rest[slashIdx...]
            }
            return "~"
        }
        return path
    }

    // Never pass arbitrary filenames, project names or instructions to the model.
    private static let knownNames: Set<String> = [
        "Library", "Caches", "Application Support", "Developer", "Containers", "Group Containers",
        "Arduino15", "opt", "usr", "local", ".cache", "Cache", "cache", "Code Cache",
        "GPUCache", "DerivedData", "Xcode", "Logs", "logs", "tmp", "Temp", "build", ".build",
        "target", "node_modules", ".git", ".venv", "Pods", ".gradle", ".npm", ".cargo", "pip",
        "dist", "vendor", ".next", "src", "data", "Database", "Backups", "Backup", "MobileSync",
        "Docker", ".docker", "vm_bundles", "VMs", "models", "blobs", "snapshots", "Ollama", ".ollama",
        "huggingface", "Claude", "Chrome", "Firefox", "Safari", "Profiles", "Local Storage", "IndexedDB"
    ]

    private func redactSegment(_ segment: String) -> (String, Bool) {
        if segment.isEmpty || segment == "~" { return (segment, false) }

        // Email address pattern
        if segment.contains("@") && segment.contains(".") && !segment.hasPrefix("@") {
            return ("<EMAIL>", true)
        }

        // UUID pattern (8-4-4-4-12)
        if segment.count == 36,
           UUID(uuidString: segment) != nil {
            return ("<UUID>", true)
        }

        // Long hex/base64 token-like string (>= 32 hex chars)
        if segment.count >= 32 {
            let hexChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF-_")
            if segment.unicodeScalars.allSatisfy({ hexChars.contains($0) }) {
                return ("<TOKEN>", true)
            }
        }

        if Self.knownNames.contains(segment) { return (segment, false) }
        return ("<REDACTED>", true)
    }
}
