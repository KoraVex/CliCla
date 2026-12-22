import Foundation
import CryptoKit

struct BrewPreview {
    let digest: String
    let count: Int
    let bytes: Int64

    static func run(_ executable: String) -> BrewPreview? {
        let output = ShellRunner.run(executable: executable, arguments: ["cleanup", "-n", "--prune=all"])
        guard output.exitCode == 0 else { return nil }
        return BrewPreview(output.stdout + "\n" + output.stderr)
    }

    init?(_ output: String) {
        let candidates = output.split(separator: "\n").filter { $0.hasPrefix("Would remove: ") }
        guard !candidates.isEmpty,
              let match = output.firstMatch(of: /would free approximately ([0-9]+(?:\.[0-9]+)?)\s*(B|bytes?|[KMGT]i?B) of disk space/),
              let value = Double(match.1), let unit = match.2.first,
              let power = "BKMGT".firstIndex(of: unit == "b" ? "B" : unit)?.utf16Offset(in: "BKMGT"),
              let size = Int64(exactly: (value * pow(1024, Double(power))).rounded()), size > 0 else { return nil }
        digest = SHA256.hash(data: Data(candidates.sorted().joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
        count = candidates.count
        bytes = size
    }
}
