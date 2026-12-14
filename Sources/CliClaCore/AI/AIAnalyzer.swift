import Foundation

/// Hybrid AI gray-zone classifier with SQLite verdict caching.
/// Supports OpenAI / OpenRouter / Ollama / LM Studio (OpenAI-compatible), Anthropic, and Gemini.
/// Note: SafetyGuard ALWAYS caps `.aiEstimate` verdicts at Risk B (`review`).
public final class AIAnalyzer: Sendable {
    private let cacheStore: ScanCacheStore

    public init(cacheStore: ScanCacheStore = ScanCacheStore()) {
        self.cacheStore = cacheStore
    }

    public enum AIError: Error, LocalizedError {
        case disabledOrMissingKey
        case invalidEndpoint
        case httpError(Int, String)
        case invalidResponseFormat(String)

        public var errorDescription: String? {
            switch self {
            case .disabledOrMissingKey:
                return "AI-анализ выключен или не задан API-ключ."
            case .invalidEndpoint:
                return "Некорректный URL AI-эндпоинта."
            case .httpError(let code, let body):
                return "HTTP \(code): \(body.prefix(240))"
            case .invalidResponseFormat(let msg):
                return "Не удалось разобрать JSON-ответ AI: \(msg)"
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

        var cachedVerdicts: [String: AIVerdict] = [:]
        var uncachedItems: [SanitizedGrayZoneItem] = []

        for item in payload.items {
            if let cached = await cacheStore.cachedAIVerdict(for: item.sanitizedPath) {
                cachedVerdicts[item.itemId] = cached
            } else {
                uncachedItems.append(item)
            }
        }

        var freshVerdicts: [AIVerdict] = []
        if !uncachedItems.isEmpty {
            guard config.isEnabled else {
                // Return cached-only findings if AI is disabled
                return mapVerdictsToFindings(
                    verdicts: Array(cachedVerdicts.values),
                    payload: payload,
                    nodesByPath: nodesByPath,
                    contextsByPath: contextsByPath
                )
            }
            if config.provider != .localEndpoint && config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw AIError.disabledOrMissingKey
            }

            // Send the exact JSON string for uncached items (or full payload if none cached)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let requestJSON: String
            if uncachedItems.count == payload.items.count {
                requestJSON = payload.exactJSONString
            } else {
                let data = (try? encoder.encode(uncachedItems)) ?? Data("[]".utf8)
                requestJSON = String(data: data, encoding: .utf8) ?? "[]"
            }

            freshVerdicts = try await callProvider(jsonPayload: requestJSON, config: config)

            // Persist fresh verdicts into SQLite cache so future scans cost 0 tokens
            let itemById = Dictionary(uniqueKeysWithValues: payload.items.map { ($0.itemId, $0) })
            for verdict in freshVerdicts {
                if let item = itemById[verdict.itemId] {
                    await cacheStore.cacheAIVerdict(sanitizedPath: item.sanitizedPath, verdict: verdict)
                }
            }
        }

        let allVerdicts = Array(cachedVerdicts.values) + freshVerdicts
        return mapVerdictsToFindings(
            verdicts: allVerdicts,
            payload: payload,
            nodesByPath: nodesByPath,
            contextsByPath: contextsByPath
        )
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
            // Even before SafetyGuard runs, never trust AI to set Risk A directly.
            let mappedRisk: RiskLevel = (rawRisk == "C") ? .personal : .review
            let ctx = contextsByPath[origPath] ?? .empty

            findings.append(
                Finding(
                    path: origPath,
                    displayName: node.name,
                    category: verdict.category.isEmpty ? "Серая зона (AI)" : verdict.category,
                    estimatedBytes: node.allocatedBytes,
                    isApproximateSize: node.hasHardlinksDeduplicated,
                    risk: mappedRisk,
                    source: .aiEstimate,
                    explanation: verdict.explanation,
                    consequence: verdict.consequence,
                    action: .moveToTrash,
                    context: ctx,
                    warnings: ["AI-оценка: проверьте перед удалением (автовыбор отключён)."],
                    isSelected: false
                )
            )
        }
        return findings
    }

    private func systemPrompt() -> String {
        """
        You are a macOS systems engineer auditing unknown ("gray zone") folders on a developer's Mac.
        For each JSON item in the input array, classify what the folder likely is and whether deleting it is safe.
        Respond ONLY with a valid JSON array of objects matching this exact schema (no markdown fences):
        [
          {
            "itemId": "gz_001",
            "suggestedRisk": "B" or "C",
            "category": "short Russian category",
            "explanation": "1 concise sentence in Russian explaining what this folder is",
            "consequence": "1 concise sentence in Russian explaining what happens if deleted",
            "recommendedAction": "trash" or "keep"
          }
        ]
        Rules:
        - NEVER suggest deleting personal data, source code repos, databases, or credentials (use "C" and "keep").
        - For VM bundles, build caches, toolchains, or runtime caches, use "B" and explain clearly that it may re-download.
        """
    }

    private func callProvider(jsonPayload: String, config: AIConfig) async throws -> [AIVerdict] {
        switch config.provider {
        case .openAI, .openRouter, .localEndpoint:
            return try await callOpenAICompatible(jsonPayload: jsonPayload, config: config)
        case .anthropic:
            return try await callAnthropic(jsonPayload: jsonPayload, config: config)
        case .gemini:
            return try await callGemini(jsonPayload: jsonPayload, config: config)
        }
    }

    private func callOpenAICompatible(jsonPayload: String, config: AIConfig) async throws -> [AIVerdict] {
        guard let url = URL(string: config.endpointURL) else { throw AIError.invalidEndpoint }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.isEmpty {
            req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }

        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt()],
                ["role": "user", "content": jsonPayload]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTP(response: response, data: data)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIError.invalidResponseFormat("Missing choices[0].message.content")
        }
        return try parseVerdictsJSON(from: content)
    }

    private func callAnthropic(jsonPayload: String, config: AIConfig) async throws -> [AIVerdict] {
        guard let url = URL(string: config.endpointURL) else { throw AIError.invalidEndpoint }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": 4096,
            "system": systemPrompt(),
            "messages": [
                ["role": "user", "content": jsonPayload]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTP(response: response, data: data)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = root["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw AIError.invalidResponseFormat("Missing content[0].text")
        }
        return try parseVerdictsJSON(from: text)
    }

    private func callGemini(jsonPayload: String, config: AIConfig) async throws -> [AIVerdict] {
        let base = config.endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/\(config.model):generateContent?key=\(config.apiKey)") else {
            throw AIError.invalidEndpoint
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt()]]
            ],
            "contents": [
                ["role": "user", "parts": [["text": jsonPayload]]]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "responseMimeType": "application/json"
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        try validateHTTP(response: response, data: data)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw AIError.invalidResponseFormat("Missing candidates[0].content.parts[0].text")
        }
        return try parseVerdictsJSON(from: text)
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIError.httpError(http.statusCode, body)
        }
    }

    public func parseVerdictsJSON(from rawText: String) throws -> [AIVerdict] {
        // Strip optional ```json ... ``` fences
        var cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let startIdx = cleaned.firstIndex(of: "["),
           let endIdx = cleaned.lastIndex(of: "]"),
           startIdx <= endIdx {
            cleaned = String(cleaned[startIdx...endIdx])
        }
        guard let data = cleaned.data(using: .utf8) else {
            throw AIError.invalidResponseFormat("Non-UTF8 output")
        }
        return try JSONDecoder().decode([AIVerdict].self, from: data)
    }
}
