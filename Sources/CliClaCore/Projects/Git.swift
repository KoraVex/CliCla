import Foundation

/// Read-only questions to Git. It takes no locks and starts no background helpers in the user's projects.
enum Git {
    static func run(_ folder: String, _ arguments: [String], timeout: TimeInterval = 3) -> ShellOutput {
        ShellRunner.run(executable: "/usr/bin/git",
                        arguments: ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", folder] + arguments,
                        timeoutSeconds: timeout)
    }

    /// nil when Git did not answer. Settings of the user may hide new files and submodules, so both are asked for by name.
    static func hasUnsavedWork(_ folder: String, timeout: TimeInterval = 3) -> Bool? {
        let status = run(folder, ["status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none"], timeout: timeout)
        return status.exitCode == 0 ? !status.stdout.isEmpty : nil
    }

    /// Commits of any local branch that no remote has. nil when Git did not answer.
    static func unpublishedCommits(_ folder: String) -> Int? {
        let out = run(folder, ["rev-list", "--count", "--branches", "HEAD", "--not", "--remotes"])
        return out.exitCode == 0 ? Int(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
    }
}
