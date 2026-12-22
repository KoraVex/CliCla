// Usage: RELEASE_SIGNING_PRIVATE_KEY=<base64> swift scripts/sign-release.swift <archive.zip>
// Writes <archive.zip>.sig. The key must be one the app trusts, otherwise every update would be refused.
import CryptoKit
import Foundation

func fail(_ text: String) -> Never {
    fputs(text + "\n", stderr)
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("Pass one archive.") }
let archive = URL(fileURLWithPath: CommandLine.arguments[1])
guard let text = ProcessInfo.processInfo.environment["RELEASE_SIGNING_PRIVATE_KEY"],
      let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else { fail("Invalid RELEASE_SIGNING_PRIVATE_KEY.") }
let updater = "Sources/CliClaCore/Updater/GitHubReleaseUpdater.swift"
guard let source = try? String(contentsOfFile: updater, encoding: .utf8),
      source.contains("\"" + key.publicKey.rawRepresentation.base64EncodedString() + "\"") else {
    fail("The app does not trust this key.")
}
do {
    let signature = try key.signature(for: Data(contentsOf: archive))
    try signature.write(to: archive.appendingPathExtension("sig"))
} catch { fail(error.localizedDescription) }
