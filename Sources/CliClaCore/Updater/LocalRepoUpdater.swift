import Foundation
import Darwin

public struct LocalRepoCheckResult: Codable, Sendable, Equatable {
    public let updateAvailable: Bool
    public let appUpdateNeeded: Bool
    public let remoteAheadCount: Int
    public let localDirty: Bool
    public let headCommit: String
    public let workspaceVersion: String
    public let installedVersion: String
    public let installedAppHash: String
    public let currentAppHash: String
    public let fetchFailed: Bool
}

public enum LocalRepoUpdateOutcome: Sendable, Equatable {
    case upToDate(String)
    case relaunchScheduled(String)
    case completed(String)
    case failed(String)
}

/// Non-blocking streaming runner for `update.sh`. Drains both pipes, so a long build cannot block.
public final class LocalRepoUpdater: Sendable {
    public init() {}

    public func isValidRepo(at path: String) -> Bool {
        let script = (path as NSString).appendingPathComponent("update.sh")
        return FileManager.default.isExecutableFile(atPath: script)
    }

    public func check(repoPath: String, allowNetworkFetch: Bool = true) async -> Result<LocalRepoCheckResult, Error> {
        let script = (repoPath as NSString).appendingPathComponent("update.sh")
        guard FileManager.default.isExecutableFile(atPath: script) else {
            return .failure(NSError(domain: "CliClaUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "update.sh не найден в \(repoPath)"]))
        }
        var args = ["--check"]
        if !allowNetworkFetch { args.append("--no-pull") }

        let res = await runStreamingScript(executable: "/bin/bash", arguments: [script] + args, onOutput: nil)
        guard res.exitCode == 0 else {
            return .failure(NSError(domain: "CliClaUpdater", code: Int(res.exitCode), userInfo: [NSLocalizedDescriptionKey: res.stderr.isEmpty ? res.stdout : res.stderr]))
        }
        guard let data = res.stdout.data(using: .utf8) else {
            return .failure(NSError(domain: "CliClaUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Пустой ответ от update.sh --check"]))
        }
        do {
            let decoded = try JSONDecoder().decode(LocalRepoCheckResult.self, from: data)
            return .success(decoded)
        } catch {
            return .failure(error)
        }
    }

    public func runUpdate(
        repoPath: String,
        fromAppPID: pid_t,
        noPull: Bool = false,
        force: Bool = false,
        onOutput: @escaping @Sendable (String) -> Void
    ) async -> LocalRepoUpdateOutcome {
        let script = (repoPath as NSString).appendingPathComponent("update.sh")
        guard FileManager.default.isExecutableFile(atPath: script) else {
            return .failed("update.sh не найден в \(repoPath)")
        }

        var args = [script, "--from-app-pid", "\(fromAppPID)"]
        if noPull { args.append("--no-pull") }
        if force { args.append("--force") }

        let res = await runStreamingScript(executable: "/bin/bash", arguments: args, onOutput: onOutput)
        let combined = [res.stdout, res.stderr].filter { !$0.isEmpty }.joined(separator: "\n")

        if res.exitCode != 0 {
            return .failed(combined.isEmpty ? "update.sh завершился с кодом \(res.exitCode)" : combined)
        }
        if combined.contains("CLICLA_RELAUNCH_SCHEDULED") {
            return .relaunchScheduled(combined)
        }
        if combined.contains("CLICLA_UP_TO_DATE") {
            return .upToDate(combined)
        }
        return .completed(combined)
    }

    private final class PipeBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var outData = Data()
        private var errData = Data()

        func appendOut(_ chunk: Data) -> String {
            lock.lock()
            defer { lock.unlock() }
            outData.append(chunk)
            return String(decoding: outData, as: UTF8.self)
        }

        func appendErr(_ chunk: Data) -> String {
            lock.lock()
            defer { lock.unlock() }
            errData.append(chunk)
            return [String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self)]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }

        func finalize(tailOut: Data, tailErr: Data) -> (String, String) {
            lock.lock()
            defer { lock.unlock() }
            outData.append(tailOut)
            errData.append(tailErr)
            return (String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
        }
    }

    private func runStreamingScript(
        executable: String,
        arguments: [String],
        onOutput: (@Sendable (String) -> Void)?
    ) async -> ShellOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                let buffer = PipeBuffer()

                outPipe.fileHandleForReading.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    if chunk.isEmpty {
                        fh.readabilityHandler = nil
                        return
                    }
                    let snap = buffer.appendOut(chunk)
                    onOutput?(snap)
                }

                errPipe.fileHandleForReading.readabilityHandler = { fh in
                    let chunk = fh.availableData
                    if chunk.isEmpty {
                        fh.readabilityHandler = nil
                        return
                    }
                    let snap = buffer.appendErr(chunk)
                    onOutput?(snap)
                }

                do {
                    try proc.run()
                    proc.waitUntilExit()
                } catch {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: ShellOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil

                let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                let (finalOut, finalErr) = buffer.finalize(tailOut: tailOut, tailErr: tailErr)

                continuation.resume(returning: ShellOutput(exitCode: proc.terminationStatus, stdout: finalOut, stderr: finalErr))
            }
        }
    }
}
