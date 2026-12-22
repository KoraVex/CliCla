import Foundation
import CryptoKit

public final class AIAnalyzer: Sendable {
    private let cacheStore: ScanCacheStore
    private let client: AIProviderClient

    public convenience init(cacheStore: ScanCacheStore = ScanCacheStore()) {
        self.init(cacheStore: cacheStore, client: AIProviderClient())
    }

    init(cacheStore: ScanCacheStore, client: AIProviderClient) {
        self.cacheStore = cacheStore
        self.client = client
    }

    public enum AIError: Error, LocalizedError {
        case disabledOrMissingKey, invalidEndpoint, invalidModel, invalidResponse, http(Int)

        public var errorDescription: String? {
            switch self {
            case .disabledOrMissingKey: return "Включите AI и проверьте API-ключ."
            case .invalidEndpoint: return "Проверьте адрес провайдера. Локальный сервер должен работать на этом Mac."
            case .invalidModel: return "Укажите корректное имя модели."
            case .invalidResponse: return "Неполный или некорректный ответ AI. Результаты не применены."
            case .http(401), .http(403): return "Провайдер отклонил API-ключ или доступ к модели."
            case .http(404): return "Проверьте модель и адрес API."
            case .http(429): return "Достигнут лимит запросов или оплаты. Повторите позже."
            case .http(let code): return "Ошибка провайдера AI (HTTP \(code))."
            }
        }
    }

    public func classify(
        payload: SanitizedPayload,
        nodesByPath: [String: ScannedNode],
        contextsByPath: [String: EnrichmentContext],
        config: AIConfig
    ) async throws -> [Finding] {
        guard !payload.items.isEmpty else { return [] }
        let request = try client.request(json: payload.exactJSONString, config: config)
        let ids = payload.items.map(\.itemId)
        // A cache hit must cover the entire inspected batch under the same prompt and model.
        let scope = try JSONEncoder().encode([config.provider.rawValue, config.endpointURL, config.model,
                                              AIProviderClient.prompt(for: config), payload.exactJSONString])
        let digest = SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined()
        var verdicts: [AIVerdict] = []
        for id in ids {
            guard let cached = await cacheStore.cachedAIVerdict(for: digest + id, itemID: id),
                  valid(cached) else { break }
            verdicts.append(cached)
        }
        if verdicts.count != ids.count {
            verdicts = try await fetch(request, ids: ids, provider: config.provider)
            for verdict in verdicts {
                await cacheStore.cacheAIVerdict(sanitizedPath: digest + verdict.itemId, verdict: verdict)
            }
        }
        return mapVerdictsToFindings(verdicts: verdicts, payload: payload,
                                     nodesByPath: nodesByPath, contextsByPath: contextsByPath)
    }

    public func checkConnection(config: AIConfig) async throws {
        let sample = #"[{"itemId":"gz_001","sanitizedPath":"<PROJECT_DIR>/node_modules","sizeMB":100,"fileCount":600,"daysSinceModified":30,"topChildren":[],"reproducible":true,"inCacheTree":false,"recentlyModified":false,"isOpenByProcess":false,"hasGitRepo":false}]"#
        let request = try client.request(json: sample, config: config)
        _ = try await fetch(request, ids: ["gz_001"], provider: config.provider)
    }

    private func fetch(_ request: URLRequest, ids: [String], provider: AIProviderKind) async throws -> [AIVerdict] {
        let text = try await client.send(request, provider: provider)
        let verdicts = try parseVerdictsJSON(from: text)
        guard verdicts.count == ids.count, Set(verdicts.map(\.itemId)) == Set(ids) else {
            throw AIError.invalidResponse
        }
        return verdicts
    }

    private func valid(_ verdict: AIVerdict) -> Bool {
        let fields = [verdict.category, verdict.explanation, verdict.consequence]
        return ["B", "C"].contains(verdict.suggestedRisk)
            && ["trash", "keep"].contains(verdict.recommendedAction)
            && !(verdict.suggestedRisk == "C" && verdict.recommendedAction == "trash")
            && verdict.category.count <= 80
            && fields.allSatisfy {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 500
                    && $0.rangeOfCharacter(from: .controlCharacters) == nil
            }
    }

    public func parseVerdictsJSON(from rawText: String) throws -> [AIVerdict] {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fence = String(repeating: "\u{60}", count: 3)
        if text.hasPrefix(fence), text.hasSuffix(fence), let line = text.firstIndex(of: "\n"),
           [fence, fence + "json"].contains(String(text[..<line])) {
            text = String(text[line...].dropLast(3))
        }
        guard let values = try? JSONDecoder().decode([AIVerdict].self, from: Data(text.utf8)),
              !values.isEmpty, values.allSatisfy(valid), Set(values.map(\.itemId)).count == values.count
        else { throw AIError.invalidResponse }
        return values
    }

    private func mapVerdictsToFindings(
        verdicts: [AIVerdict],
        payload: SanitizedPayload,
        nodesByPath: [String: ScannedNode],
        contextsByPath: [String: EnrichmentContext]
    ) -> [Finding] {
        var findings: [Finding] = []
        for verdict in verdicts {
            guard let origPath = payload.originalPathById[verdict.itemId],
                  let node = nodesByPath[origPath] else { continue }

            let rawRisk = verdict.suggestedRisk.uppercased()
            let ctx = contextsByPath[origPath] ?? .empty
            let inspected = payload.items.first { $0.itemId == verdict.itemId }
            let keep = rawRisk == "C" || verdict.recommendedAction == "keep"
                || inspected?.reproducible != true || !LocalEvidence(node, context: ctx).reproducible
            let mappedRisk: RiskLevel = keep ? .personal : .review
            let veto = keep && verdict.recommendedAction == "trash"

            findings.append(
                Finding(
                    path: origPath,
                    displayName: node.name,
                    category: verdict.category.isEmpty ? "Серая зона (AI)" : verdict.category,
                    estimatedBytes: node.allocatedBytes,
                    isApproximateSize: node.hasHardlinksDeduplicated,
                    risk: mappedRisk,
                    source: .aiEstimate,
                    explanation: veto ? "Локальная проверка не подтвердила возможность восстановления данных." : verdict.explanation,
                    consequence: veto ? "Возможна потеря уникальных файлов. Удаление заблокировано." : verdict.consequence,
                    action: .moveToTrash,
                    context: ctx,
                    warnings: keep ? ["Сохранить. Очистка заблокирована."] : ["AI-оценка: проверьте перед удалением (автовыбор отключён)."],
                    isSelected: false, isBlockedBySafety: keep
                ).matchingSnapshot(node.scannedIdentity)
            )
        }
        return findings
    }

}
