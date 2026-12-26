import Foundation

public struct ShellOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

public enum ShellRunner {
    /// Without developer tools these are stubs that open an installation window when run.
    private static let stubs: Set<String> = ["/usr/bin/git", "/usr/bin/xcrun"]
    private static let hasDeveloperTools = run(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeoutSeconds: 5).exitCode == 0

    public static let timedOut: Int32 = -2

    public static func run(executable: String, arguments: [String], timeoutSeconds: TimeInterval = 15) -> ShellOutput {
        if stubs.contains(executable), !hasDeveloperTools {
            return ShellOutput(exitCode: -1, stdout: "", stderr: "Developer tools are not installed")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Woken by the end of the process. Polling with a pause cost 50 ms per command, and a check of one file runs several.
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }

        do {
            try process.run()
        } catch {
            return ShellOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Drain both streams while the child runs, even if its output exceeds the pipe buffer.
        let stdout = PipeReader(stdoutPipe.fileHandleForReading)
        let stderr = PipeReader(stderrPipe.fileHandleForReading)
        if ended.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            // Return only when the command is really over: the caller reports the outcome and may start the next one.
            process.terminate()
            if ended.wait(timeout: .now() + 3) == .timedOut {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                ended.wait()
            }
            return ShellOutput(exitCode: timedOut, stdout: "", stderr: "Timed out after \(timeoutSeconds)s")
        }

        guard let outData = stdout.finish(), let errData = stderr.finish() else {
            return ShellOutput(exitCode: -3, stdout: "", stderr: "Incomplete command output")
        }
        return ShellOutput(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }
}

private final class PipeReader: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    // Only the reader writes. finish() accesses data after the semaphore signals.
    private var data: Data?

    init(_ handle: FileHandle) {
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { done.signal() }
            do {
                var buffer = Data()
                let limit = 16 * 1024 * 1024
                var overflow = false
                while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
                    if buffer.count + chunk.count > limit { overflow = true }
                    if !overflow { buffer.append(chunk) }
                }
                if !overflow { data = buffer }
            } catch { data = nil }
        }
    }

    func finish() -> Data? {
        done.wait(timeout: .now() + 2) == .success ? data : nil
    }
}
