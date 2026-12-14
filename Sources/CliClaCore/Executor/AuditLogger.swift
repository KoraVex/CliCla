import Foundation

/// Persistent JSONL audit log recording every dry-run and real cleanup action.
public actor AuditLogger {
    public let logFilePath: String

    public init(logFilePath: String? = nil) {
        if let logFilePath {
            self.logFilePath = logFilePath
        } else {
            let dir = "\(NSHomeDirectory())/Library/Application Support/CliCla"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            self.logFilePath = "\(dir)/audit.jsonl"
        }
    }

    public func record(_ entry: AuditEntry) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entry),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")

        let url = URL(fileURLWithPath: logFilePath)
        if FileManager.default.fileExists(atPath: logFilePath) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            }
        } else {
            try? Data(line.utf8).write(to: url, options: .atomic)
        }
    }

    public func readHistory(limit: Int = 200) -> [AuditEntry] {
        guard let content = try? String(contentsOfFile: logFilePath, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let lines = content.split(separator: "\n").suffix(limit)
        return lines.compactMap { line in
            try? decoder.decode(AuditEntry.self, from: Data(line.utf8))
        }.reversed()
    }
}
