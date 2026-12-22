import Foundation

public struct ShellOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

public enum ShellRunner {
    public static func run(executable: String, arguments: [String], timeoutSeconds: TimeInterval = 15) -> ShellOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return ShellOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Drain both streams while the child runs, even if its output exceeds the pipe buffer.
        let stdout = PipeReader(stdoutPipe.fileHandleForReading)
        let stderr = PipeReader(stderrPipe.fileHandleForReading)
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return ShellOutput(exitCode: -2, stdout: "", stderr: "Timed out after \(timeoutSeconds)s")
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
