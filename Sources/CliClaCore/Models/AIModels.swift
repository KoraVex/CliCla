import Foundation

public enum AIProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case openAI = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case openRouter = "openrouter"
    case localEndpoint = "local_endpoint"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI (BYOK)"
        case .anthropic: return "Anthropic Claude (BYOK)"
        case .gemini: return "Google Gemini (BYOK)"
        case .openRouter: return "OpenRouter (BYOK)"
        case .localEndpoint: return "Локальный сервер (Ollama / LM Studio / MLX)"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1/chat/completions"
        case .anthropic: return "https://api.anthropic.com/v1/messages"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/models"
        case .openRouter: return "https://openrouter.ai/api/v1/chat/completions"
        case .localEndpoint: return "http://127.0.0.1:11434/v1/chat/completions"
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .anthropic: return "claude-3-5-haiku-latest"
        case .gemini: return "gemini-2.5-flash"
        case .openRouter: return "google/gemini-2.5-flash"
        case .localEndpoint: return "qwen2.5:7b"
        }
    }
}

public struct AIConfig: Codable, Sendable, Equatable {
    public var provider: AIProviderKind
    public var endpointURL: String
    public var model: String
    public var apiKey: String
    public var isEnabled: Bool

    public init(
        provider: AIProviderKind = .openRouter,
        endpointURL: String = AIProviderKind.openRouter.defaultBaseURL,
        model: String = AIProviderKind.openRouter.defaultModel,
        apiKey: String = "",
        isEnabled: Bool = false
    ) {
        self.provider = provider
        self.endpointURL = endpointURL
        self.model = model
        self.apiKey = apiKey
        self.isEnabled = isEnabled
    }
}

public struct SanitizedGrayZoneItem: Codable, Sendable, Equatable {
    public let itemId: String
    public let sanitizedPath: String
    public let sizeMB: Int
    public let fileCount: Int
    public let daysSinceModified: Int
    public let topChildren: [String]
    public let isOpenByProcess: Bool
    public let hasGitRepo: Bool

    public init(
        itemId: String,
        sanitizedPath: String,
        sizeMB: Int,
        fileCount: Int,
        daysSinceModified: Int,
        topChildren: [String],
        isOpenByProcess: Bool,
        hasGitRepo: Bool
    ) {
        self.itemId = itemId
        self.sanitizedPath = sanitizedPath
        self.sizeMB = sizeMB
        self.fileCount = fileCount
        self.daysSinceModified = daysSinceModified
        self.topChildren = topChildren
        self.isOpenByProcess = isOpenByProcess
        self.hasGitRepo = hasGitRepo
    }
}

public struct SanitizedPayload: Sendable, Equatable {
    public let items: [SanitizedGrayZoneItem]
    public let originalPathById: [String: String]
    public let blockedPathsCount: Int
    public let redactedSegmentsCount: Int
    /// Byte-exact UTF-8 JSON buffer that will be displayed in Payload Inspector AND sent verbatim to AI.
    public let exactJSONString: String

    public init(
        items: [SanitizedGrayZoneItem],
        originalPathById: [String: String],
        blockedPathsCount: Int,
        redactedSegmentsCount: Int,
        exactJSONString: String
    ) {
        self.items = items
        self.originalPathById = originalPathById
        self.blockedPathsCount = blockedPathsCount
        self.redactedSegmentsCount = redactedSegmentsCount
        self.exactJSONString = exactJSONString
    }
}

public struct AIVerdict: Codable, Sendable, Equatable {
    public let itemId: String
    public let suggestedRisk: String
    public let category: String
    public let explanation: String
    public let consequence: String
    public let recommendedAction: String

    public init(
        itemId: String,
        suggestedRisk: String,
        category: String,
        explanation: String,
        consequence: String,
        recommendedAction: String
    ) {
        self.itemId = itemId
        self.suggestedRisk = suggestedRisk
        self.category = category
        self.explanation = explanation
        self.consequence = consequence
        self.recommendedAction = recommendedAction
    }
}
