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
/// with SHA-256 and mandatory Ed25519 signature verification (`CryptoKit`).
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
                assetDownloadURL: findAsset(suffix: ".zip"),
                sha256DownloadURL: findAsset(suffix: ".zip.sha256"),
                sigDownloadURL: findAsset(suffix: ".zip.sig")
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
        guard !trustedPublicKeysBase64.isEmpty else { return false }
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

    // A verified ZIP authenticates the publisher. macOS separately identifies the app
    // using the installed designated requirement. Never silently drop that identity.
    static func preservesSigningIdentity(installed: String, replacement: String) -> Bool {
        let tool = "/usr/bin/codesign"
        let current = ShellRunner.run(executable: tool, arguments: ["-d", "-r-", "--verbose=4", installed])
        guard current.exitCode == 0 else { return false }
        let lines = (current.stdout + "\n" + current.stderr).split(separator: "\n")
        if lines.contains("Signature=adhoc") { return true }
        let prefix = "designated => "
        guard let rule = lines.first(where: { $0.hasPrefix(prefix) })?.dropFirst(prefix.count), !rule.isEmpty else { return false }
        return ShellRunner.run(executable: tool, arguments: ["--verify", "--deep", "--strict", "-R=" + String(rule), replacement]).exitCode == 0
    }

    /// The signature covers the ZIP, not the page around it. The version inside must be the promised one and newer,
    /// otherwise an old signed archive could be offered again under a new name.
    static func mismatch(app: String, tag: String, installed: String?) -> String? {
        guard let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist"),
              info["CFBundleIdentifier"] as? String == "com.clicla.app",
              let version = info["CFBundleShortVersionString"] as? String else { return "В архиве другая программа." }
        guard CliClaVersion.compareSemVer(version, tag) == 0 else { return "Версия в архиве не совпадает с версией релиза." }
        if let installed, CliClaVersion.compareSemVer(version, installed) <= 0 { return "Установлена такая же или более новая версия." }
        return nil
    }

    public enum GitHubInstallOutcome: Sendable, Equatable {
        case relaunchScheduled(String)
        case failed(String)
    }

    /// Downloads the release archive (`.zip`), verifies SHA-256 (and Ed25519 `.sig` with pinned keys),
    /// extracts via `ditto`, and spawns a detached `nohup` atomic swap + relaunch into `/Applications/CliCla.app`.
    public func downloadAndInstall(
        release: GitHubReleaseInfo,
        fromAppPID: pid_t,
        onProgress: @escaping @Sendable (String) -> Void
    ) async -> GitHubInstallOutcome {
        guard let assetURLStr = release.assetDownloadURL,
              let assetURL = URL(string: assetURLStr), assetURL.scheme == "https", assetURL.pathExtension == "zip" else {
            return .failed("В релизе \(release.tagName) отсутствует .zip ассет.")
        }

        onProgress("Скачиваю релиз \(release.tagName)...")
        guard !trustedPublicKeysBase64.isEmpty,
              let shaURL = release.sha256DownloadURL.flatMap(URL.init(string:)), shaURL.scheme == "https",
              let sigURL = release.sigDownloadURL.flatMap(URL.init(string:)), sigURL.scheme == "https" else {
            return .failed("Для установки требуются SHA-256, подпись Ed25519 и доверенный ключ.")
        }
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

        onProgress("Проверяю SHA-256 и подпись Ed25519...")
        guard let (shaData, shaResponse) = try? await URLSession.shared.data(from: shaURL),
              (shaResponse as? HTTPURLResponse)?.statusCode == 200,
              let expectedHex = String(data: shaData, encoding: .utf8),
              verifySHA256(data: archiveData, expectedHex: expectedHex) else {
            return .failed("Проверка SHA-256 не пройдена — установка прервана.")
        }
        guard let (sigData, sigResponse) = try? await URLSession.shared.data(from: sigURL),
              (sigResponse as? HTTPURLResponse)?.statusCode == 200,
              verifyEd25519(data: archiveData, signatureData: sigData) else {
            return .failed("Проверка подписи Ed25519 не пройдена — установка прервана.")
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

            if let problem = Self.mismatch(app: stagedApp.path, tag: release.tagName, installed: CliClaVersion.installedOnDiskVersion()) {
                try? FileManager.default.removeItem(at: stagingRoot)
                return .failed(problem)
            }

            guard Self.preservesSigningIdentity(installed: "/Applications/CliCla.app", replacement: stagedApp.path) else {
                try? FileManager.default.removeItem(at: stagingRoot)
                return .failed("Подпись релиза отличается от установленной. Для сохранения разрешений обновите CliCla из локального репозитория.")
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
            if kill -0 "$OLD_PID" 2>/dev/null; then
                kill -TERM "$OLD_PID" 2>/dev/null || true
                for _ in $(seq 1 50); do
                    if ! kill -0 "$OLD_PID" 2>/dev/null; then break; fi
                    sleep 0.2
                done
            fi
            if kill -0 "$OLD_PID" 2>/dev/null; then
                echo "CliCla is still running, the update was not installed."
                exit 1
            fi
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
