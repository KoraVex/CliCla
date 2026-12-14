import Foundation
import CryptoKit

public struct GitHubReleaseInfo: Codable, Sendable, Equatable {
    public let tagName: String
    public let name: String
    public let body: String
    public let htmlURL: String
    public let assetDownloadURL: String?
    public let sha256DownloadURL: String?
    public let sigDownloadURL: String?

    public init(
        tagName: String,
        name: String,
        body: String,
        htmlURL: String,
        assetDownloadURL: String?,
        sha256DownloadURL: String?,
        sigDownloadURL: String?
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.assetDownloadURL = assetDownloadURL
        self.sha256DownloadURL = sha256DownloadURL
        self.sigDownloadURL = sigDownloadURL
    }
}

public enum GitHubUpdateStatus: Sendable, Equatable {
    case upToDate(installed: String)
    /// The bundle on disk in /Applications is already newer than the running process.
    case restartRequired(running: String, installed: String)
    case updateAvailable(GitHubReleaseInfo, installed: String)
    case notConfigured
    case failed(String)
}

/// Checks GitHub Releases against the ON-DISK `/Applications/CliCla.app` version
/// (never offering a rollback when disk is already newer than launch-time memory),
/// with SHA-256 and optional Ed25519 signature verification (`CryptoKit`).
public final class GitHubReleaseUpdater: Sendable {
    public static let defaultRepoSlug = "KoraVex/CliCla"
    public static let defaultTrustedPublicKeysBase64: [String] = [
        "HfTqIW30gePUa7MtAjCkVVJqXKF0SJj0MjGaFGBYLkU="
    ]

    public let trustedPublicKeysBase64: [String]

    public init(trustedPublicKeysBase64: [String] = GitHubReleaseUpdater.defaultTrustedPublicKeysBase64) {
        self.trustedPublicKeysBase64 = trustedPublicKeysBase64
    }

    public func checkLatestRelease(
        repoSlug: String,
        runningVersion: String = CliClaVersion.runningVersion(),
        installedVersion: String? = CliClaVersion.installedOnDiskVersion()
    ) async -> GitHubUpdateStatus {
        // 1. If the on-disk bundle is already newer than the running process -> prompt restart!
        if let installed = installedVersion,
           CliClaVersion.compareSemVer(installed, runningVersion) > 0 {
            return .restartRequired(running: runningVersion, installed: installed)
        }

        let effectiveInstalled = installedVersion ?? runningVersion
        let trimmedRepo = repoSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedRepo.contains("/"),
              let url = URL(string: "https://api.github.com/repos/\(trimmedRepo)/releases/latest") else {
            return .notConfigured
        }

        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CliCla/\(runningVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failed("GitHub API HTTP \(http.statusCode)")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                return .failed("Некорректный ответ GitHub Releases API.")
            }

            let assets = (json["assets"] as? [[String: Any]]) ?? []
            func findAsset(suffix: String) -> String? {
                for a in assets {
                    if let name = a["name"] as? String,
                       name.lowercased().hasSuffix(suffix),
                       let dl = a["browser_download_url"] as? String {
                        return dl
                    }
                }
                return nil
            }

            let info = GitHubReleaseInfo(
                tagName: tag,
                name: (json["name"] as? String) ?? tag,
                body: (json["body"] as? String) ?? "",
                htmlURL: (json["html_url"] as? String) ?? "https://github.com/\(trimmedRepo)/releases",
                assetDownloadURL: findAsset(suffix: ".zip") ?? findAsset(suffix: ".dmg"),
                sha256DownloadURL: findAsset(suffix: ".sha256"),
                sigDownloadURL: findAsset(suffix: ".sig")
            )

            if CliClaVersion.compareSemVer(tag, effectiveInstalled) > 0 {
                return .updateAvailable(info, installed: effectiveInstalled)
            }
            return .upToDate(installed: effectiveInstalled)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public func verifySHA256(data: Data, expectedHex: String) -> Bool {
        let digest = SHA256.hash(data: data)
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()
        let cleanedExpected = expectedHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
            .first
            .map(String.init)?
            .lowercased() ?? ""
        return !cleanedExpected.isEmpty && actualHex == cleanedExpected
    }

    public func verifyEd25519(data: Data, signatureData: Data) -> Bool {
        guard !trustedPublicKeysBase64.isEmpty else { return true }
        for b64 in trustedPublicKeysBase64 {
            guard let keyBytes = Data(base64Encoded: b64),
                  let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyBytes) else {
                continue
            }
            if pubKey.isValidSignature(signatureData, for: data) {
                return true
            }
        }
        return false
    }

    public enum GitHubInstallOutcome: Sendable, Equatable {
        case relaunchScheduled(String)
        case failed(String)
    }

    /// Downloads the release archive (`.zip`), verifies SHA-256 (and Ed25519 `.sig` if trusted keys are set),
    /// extracts via `ditto`, and spawns a detached `nohup` atomic swap + relaunch into `/Applications/CliCla.app`.
    public func downloadAndInstall(
        release: GitHubReleaseInfo,
        fromAppPID: pid_t,
        onProgress: @escaping @Sendable (String) -> Void
    ) async -> GitHubInstallOutcome {
        guard let assetURLStr = release.assetDownloadURL,
              let assetURL = URL(string: assetURLStr) else {
            return .failed("В релизе \(release.tagName) отсутствует .zip/.dmg ассет.")
        }

        onProgress("Скачиваю релиз \(release.tagName)...")
        let archiveData: Data
        do {
            let (data, resp) = try await URLSession.shared.data(from: assetURL)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failed("Ошибка загрузки ассета: HTTP \(http.statusCode)")
            }
            archiveData = data
        } catch {
            return .failed("Ошибка сети при загрузке: \(error.localizedDescription)")
        }

        // Verify SHA-256 if published
        if let shaURLStr = release.sha256DownloadURL, let shaURL = URL(string: shaURLStr) {
            onProgress("Проверяю SHA-256 контрольную сумму...")
            guard let (shaData, _) = try? await URLSession.shared.data(from: shaURL),
                  let expectedHex = String(data: shaData, encoding: .utf8),
                  verifySHA256(data: archiveData, expectedHex: expectedHex) else {
                return .failed("Проверка SHA-256 не пройдена — установка прервана.")
            }
        }

        // Verify Ed25519 signature if trusted keys are configured
        if !trustedPublicKeysBase64.isEmpty {
            onProgress("Проверяю криптографическую подпись Ed25519...")
            guard let sigURLStr = release.sigDownloadURL,
                  let sigURL = URL(string: sigURLStr),
                  let (sigData, _) = try? await URLSession.shared.data(from: sigURL),
                  verifyEd25519(data: archiveData, signatureData: sigData) else {
                return .failed("Проверка подписи Ed25519 не пройдена — установка прервана.")
            }
        }

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("clicla-gh-update-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            let archivePath = stagingRoot.appendingPathComponent("release.zip")
            try archiveData.write(to: archivePath, options: .atomic)

            onProgress("Распаковываю архив (ditto)...")
            let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let dittoRes = ShellRunner.run(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", archivePath.path, extractDir.path],
                timeoutSeconds: 60
            )
            guard dittoRes.exitCode == 0 else {
                try? FileManager.default.removeItem(at: stagingRoot)
                return .failed("Ошибка распаковки ditto: \(dittoRes.stderr)")
            }

            let stagedApp = extractDir.appendingPathComponent("CliCla.app")
            guard FileManager.default.isExecutableFile(atPath: stagedApp.appendingPathComponent("Contents/MacOS/CliClaApp").path) else {
                try? FileManager.default.removeItem(at: stagingRoot)
                return .failed("В архиве не найден CliCla.app/Contents/MacOS/CliClaApp.")
            }

            onProgress("Планирую атомарную подмену /Applications/CliCla.app и перезапуск...")
            let logDir = "\(NSHomeDirectory())/Library/Logs/CliCla"
            try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
            let logFile = "\(logDir)/github-update-relaunch.log"

            let relaunchScript = """
            set -euo pipefail
            OLD_PID="$1"
            STAGING_ROOT="$2"
            STAGED_APP="$3"
            TARGET_APP="/Applications/CliCla.app"
            BACKUP_APP="/Applications/.CliCla.app.old.$$"
            NEW_APP="/Applications/.CliCla.app.new.$$"
            SWAP_COMPLETED=0
            cleanup() {
                if [[ "$SWAP_COMPLETED" -eq 0 && ! -d "$TARGET_APP" && -d "$BACKUP_APP" ]]; then
                    mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
                fi
                rm -rf "$NEW_APP" "$STAGING_ROOT" 2>/dev/null || true
            }
            trap cleanup EXIT
            for _ in $(seq 1 50); do
                if ! kill -0 "$OLD_PID" 2>/dev/null; then break; fi
                sleep 0.2
            done
            kill -0 "$OLD_PID" 2>/dev/null && kill -TERM "$OLD_PID" 2>/dev/null && sleep 1 || true
            rm -rf "$NEW_APP" "$BACKUP_APP"
            cp -R "$STAGED_APP" "$NEW_APP"
            [[ -d "$TARGET_APP" ]] && mv "$TARGET_APP" "$BACKUP_APP"
            mv "$NEW_APP" "$TARGET_APP"
            SWAP_COMPLETED=1
            rm -rf "$BACKUP_APP"
            open -a "$TARGET_APP"
            """

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            proc.arguments = ["/bin/bash", "-c", relaunchScript, "_", "\(fromAppPID)", stagingRoot.path, stagedApp.path]
            FileManager.default.createFile(atPath: logFile, contents: nil)
            if let fh = FileHandle(forWritingAtPath: logFile) {
                proc.standardOutput = fh
                proc.standardError = fh
            }
            proc.standardInput = FileHandle.nullDevice
            try proc.run()

            return .relaunchScheduled("Обновление \(release.tagName) проверено и готово к перезапуску.")
        } catch {
            try? FileManager.default.removeItem(at: stagingRoot)
            return .failed("Ошибка подготовки обновления: \(error.localizedDescription)")
        }
    }
}
