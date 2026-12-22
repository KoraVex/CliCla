import Foundation

public enum LocalAIRuntime: String, Codable, Sendable, CaseIterable, Identifiable {
    case ollama = "Ollama"
    case lmStudio = "LM Studio"
    case huggingFace = "HuggingFace"

    public var id: String { rawValue }
}

public struct LocalAIModelRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: String { "\(runtime.rawValue)::\(path)::\(name)" }
    public let name: String
    public let runtime: LocalAIRuntime
    public let scannedIdentity: FileIdentity?
    public let path: String
    public let allocatedBytes: Int64
    public let ollamaModelTag: String?

    public init(
        name: String,
        runtime: LocalAIRuntime,
        path: String,
        allocatedBytes: Int64,
        ollamaModelTag: String? = nil
    ) {
        self.name = name
        self.runtime = runtime
        self.scannedIdentity = FileIdentity(path: path)
        self.path = path
        self.allocatedBytes = allocatedBytes
        self.ollamaModelTag = ollamaModelTag
    }
}

/// Discovers individual local AI models across Ollama, LM Studio, and HuggingFace cache,
/// allowing per-model inspection and safe removal (`ollama rm <tag>` or Move to Trash).
public final class LocalAIModelsScanner: Sendable {
    public init() {}

    public func scan(
        homeDirectory: String = NSHomeDirectory(),
        scanner: DiskScanner = DiskScanner(),
        token: ScanCancellationToken? = nil
    ) -> [LocalAIModelRecord] {
        var results: [LocalAIModelRecord] = []
        results.append(contentsOf: scanOllamaModels(homeDirectory: homeDirectory))
        results.append(contentsOf: scanLMStudioModels(homeDirectory: homeDirectory, scanner: scanner, token: token))
        results.append(contentsOf: scanHuggingFaceModels(homeDirectory: homeDirectory, scanner: scanner, token: token))
        return results.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    public func buildRemovalFinding(for model: LocalAIModelRecord) -> Finding {
        if let tag = model.ollamaModelTag {
            let bin = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/ollama")
                ? "/opt/homebrew/bin/ollama"
                : "/usr/local/bin/ollama"
            return Finding(
                path: model.path,
                displayName: "Ollama: \(model.name)",
                category: "Локальные AI-модели",
                estimatedBytes: model.allocatedBytes,
                risk: .review,
                source: .deterministicRule,
                explanation: "Локальная LLM-модель Ollama (\(tag)).",
                consequence: "Удаляется штатной командой `ollama rm \(tag)`. Можно перекачать через `ollama pull`.",
                action: .nativeCommand(executable: bin, arguments: ["rm", tag], displayCommand: "ollama rm \(tag)"),
                isSelected: false
            ).matchingSnapshot(model.scannedIdentity)
        }

        return Finding(
            path: model.path,
            displayName: "\(model.runtime.rawValue): \(model.name)",
            category: "Локальные AI-модели",
            estimatedBytes: model.allocatedBytes,
            risk: .review,
            source: .deterministicRule,
            explanation: "Закэшированные веса модели (\(model.runtime.rawValue)).",
            consequence: "Модель будет перенесена в Корзину (можно восстановить или скачать заново).",
            action: .moveToTrash,
            isSelected: false
        ).matchingSnapshot(model.scannedIdentity)
    }

    /// The full name Ollama itself uses: `registry.ollama.ai/library/llama3.2/latest` is `llama3.2:latest`,
    /// but a model of another author or registry keeps both, otherwise a namesake would be removed.
    static func ollamaName(manifest path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return nil }
        let name = "\(parts[2]):\(parts[3])"
        if parts[0] != "registry.ollama.ai" { return "\(parts[0])/\(parts[1])/\(name)" }
        return parts[1] == "library" ? name : "\(parts[1])/\(name)"
    }

    private func scanOllamaModels(homeDirectory: String) -> [LocalAIModelRecord] {
        let manifestsRoot = "\(homeDirectory)/.ollama/models/manifests"
        let blobsRoot = "\(homeDirectory)/.ollama/models/blobs"
        let fm = FileManager.default
        guard fm.fileExists(atPath: manifestsRoot) else { return [] }

        var records: [LocalAIModelRecord] = []
        guard let enumerator = fm.enumerator(atPath: manifestsRoot) else { return [] }
        while let rel = enumerator.nextObject() as? String {
            let full = (manifestsRoot as NSString).appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), !isDir.boolValue else { continue }
            guard let data = fm.contents(atPath: full),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            var totalBytes: Int64 = 0
            if let layers = json["layers"] as? [[String: Any]] {
                for layer in layers {
                    if let sz = layer["size"] as? Int64 {
                        totalBytes += sz
                    } else if let szNum = layer["size"] as? NSNumber {
                        totalBytes += szNum.int64Value
                    }
                }
            }

            // `ollama rm` cannot be undone, so an unclear name is never offered.
            guard let tag = Self.ollamaName(manifest: rel) else { continue }

            if totalBytes > 0 {
                records.append(
                    LocalAIModelRecord(
                        name: tag,
                        runtime: .ollama,
                        path: blobsRoot,
                        allocatedBytes: totalBytes,
                        ollamaModelTag: tag
                    )
                )
            }
        }
        return records
    }

    private func scanLMStudioModels(homeDirectory: String, scanner: DiskScanner, token: ScanCancellationToken?) -> [LocalAIModelRecord] {
        let roots = [
            "\(homeDirectory)/.lmstudio/models",
            "\(homeDirectory)/.cache/lm-studio/models"
        ]
        let fm = FileManager.default
        var records: [LocalAIModelRecord] = []
        var seen = Set<String>()

        for root in roots where fm.fileExists(atPath: root) {
            guard let publishers = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for pub in publishers where !pub.hasPrefix(".") {
                let pubPath = (root as NSString).appendingPathComponent(pub)
                guard let repos = try? fm.contentsOfDirectory(atPath: pubPath) else { continue }
                for repo in repos where !repo.hasPrefix(".") {
                    let repoPath = (pubPath as NSString).appendingPathComponent(repo)
                    guard seen.insert(repoPath).inserted,
                          let measured = scanner.measurePath(repoPath, token: token),
                          measured.allocatedBytes >= 10 * 1024 * 1024 else { continue }
                    records.append(
                        LocalAIModelRecord(
                            name: "\(pub)/\(repo)",
                            runtime: .lmStudio,
                            path: repoPath,
                            allocatedBytes: measured.allocatedBytes
                        )
                    )
                }
            }
        }
        return records
    }

    private func scanHuggingFaceModels(homeDirectory: String, scanner: DiskScanner, token: ScanCancellationToken?) -> [LocalAIModelRecord] {
        let hubRoot = "\(homeDirectory)/.cache/huggingface/hub"
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: hubRoot) else { return [] }

        var records: [LocalAIModelRecord] = []
        for entry in entries where entry.hasPrefix("models--") {
            let full = (hubRoot as NSString).appendingPathComponent(entry)
            guard let measured = scanner.measurePath(full, token: token),
                  measured.allocatedBytes >= 10 * 1024 * 1024 else { continue }
            let cleanName = entry
                .replacingOccurrences(of: "models--", with: "")
                .replacingOccurrences(of: "--", with: "/")
            records.append(
                LocalAIModelRecord(
                    name: cleanName,
                    runtime: .huggingFace,
                    path: full,
                    allocatedBytes: measured.allocatedBytes
                )
            )
        }
        return records
    }
}
