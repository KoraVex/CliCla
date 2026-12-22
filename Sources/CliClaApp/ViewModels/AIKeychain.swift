import Foundation
import Security
import CliClaCore

enum AIKeychain {
    private static func query(_ provider: AIProviderKind) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "CliCla.AI",
         kSecAttrAccount as String: provider.rawValue]
    }

    // Look up credentials only for an explicit cloud request, never at launch.
    static func forRequest(_ config: AIConfig, loadKey: (AIProviderKind) throws -> String = load) throws -> AIConfig {
        guard config.isEnabled, config.apiKey.isEmpty, config.provider != .localEndpoint,
              config.endpointURL == config.provider.defaultBaseURL else { return config }
        var request = config
        do {
            request.apiKey = try loadKey(config.provider)
        } catch let error as NSError where error.domain == NSOSStatusErrorDomain && error.code == Int(errSecItemNotFound) {
            throw AIAnalyzer.AIError.disabledOrMissingKey
        }
        return request
    }

    static func load(_ provider: AIProviderKind) throws -> String {
        var request = query(provider)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return value
    }

    // A migration must never overwrite a key already stored by another installation.
    static func importLegacy(_ config: AIConfig) throws {
        var entry = query(config.provider)
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        entry[kSecValueData as String] = Data(config.apiKey.utf8)
        let status = SecItemAdd(entry as CFDictionary, nil)
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func save(_ config: AIConfig) throws {
        let request = query(config.provider)
        let value = [kSecValueData as String: Data(config.apiKey.utf8)]
        let status = SecItemUpdate(request as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound { return try importLegacy(config) }
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func delete(_ provider: AIProviderKind) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
