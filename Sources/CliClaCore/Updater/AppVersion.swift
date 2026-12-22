import Foundation

public enum CliClaVersion {
    /// Must match root `VERSION` file (verified by unit tests).
    public static let current = "1.15.0"

    /// Reads the on-disk bundle version from `/Applications/CliCla.app/Contents/Info.plist`
    /// (so a running app never offers a rollback after `update.sh` already swapped the bundle on disk).
    public static func installedOnDiskVersion(appPath: String = "/Applications/CliCla.app") -> String? {
        let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOfFile: plistPath) else { return nil }
        return dict["CFBundleShortVersionString"] as? String
    }

    public static func runningVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? current
    }

    /// SemVer comparison supporting optional `v` prefix and `-prerelease` suffixes.
    /// Returns `< 0` if lhs < rhs, `0` if equal, `> 0` if lhs > rhs.
    public static func compareSemVer(_ lhs: String, _ rhs: String) -> Int {
        let (lNums, lPre) = parseSemVer(lhs)
        let (rNums, rPre) = parseSemVer(rhs)

        let count = max(lNums.count, rNums.count)
        for i in 0..<count {
            let a = i < lNums.count ? lNums[i] : 0
            let b = i < rNums.count ? rNums[i] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        // Release (nil prerelease) > Pre-release
        switch (lPre, rPre) {
        case (nil, nil): return 0
        case (nil, .some): return 1
        case (.some, nil): return -1
        case (.some(let a), .some(let b)):
            return a == b ? 0 : (a < b ? -1 : 1)
        }
    }

    private static func parseSemVer(_ raw: String) -> ([Int], String?) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        let parts = s.split(separator: "-", maxSplits: 1)
        let nums = parts[0].split(separator: ".").map { Int($0) ?? 0 }
        let pre = parts.count > 1 ? String(parts[1]) : nil
        return (nums, pre)
    }
}
