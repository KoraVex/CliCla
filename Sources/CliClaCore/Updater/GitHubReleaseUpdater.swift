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
    public let trustedPublicKeysBase64: [String]

    public init(trustedPublicKeysBase64: [String] = []) {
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
}
