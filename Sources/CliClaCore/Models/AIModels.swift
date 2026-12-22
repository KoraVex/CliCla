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
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic Claude"
        case .gemini: return "Google Gemini"
        case .openRouter: return "OpenRouter"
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
        case .openAI: return "gpt-6-luna"
        case .anthropic: return "claude-haiku-5-5"
        case .gemini: return "gemini-3.5-flash-lite"
        case .openRouter: return "google/gemini-3.5-flash-lite"
        case .localEndpoint: return "qwen2.5:7b"
        }
    }
}

extension AIProviderKind {
    /// Former defaults that the service has switched off or announced it will. Another model chosen by hand stays.
    private var retiredModels: Set<String> {
        switch self {
        case .openAI: return ["gpt-4o-mini"]
        case .anthropic: return ["claude-3-5-haiku-latest"]
        case .gemini: return ["gemini-2.5-flash"]
        case .openRouter: return ["google/gemini-2.5-flash"]
        case .localEndpoint: return []
        }
    }

    public func current(_ model: String) -> String { retiredModels.contains(model) ? defaultModel : model }
}

public struct AIConfig: Codable, Sendable, Equatable {
    public var provider: AIProviderKind {
        didSet {
            if provider != oldValue {
                apiKey = ""
                endpointURL = provider.defaultBaseURL
                model = provider.defaultModel
            }
        }
    }
    public var endpointURL: String {
        didSet { if endpointURL != oldValue { apiKey = "" } }
    }
    public var respondInEnglish = false
    public var model: String
    public var apiKey: String = ""

    // Credentials never participate in preferences or exported configuration.
    private enum CodingKeys: String, CodingKey {
        case provider, endpointURL, model, isEnabled
    }
    public var isEnabled: Bool

    public init(
        provider: AIProviderKind = .openRouter,
        endpointURL: String? = nil,
        model: String? = nil,
        apiKey: String = "",
        isEnabled: Bool = false
    ) {
        self.provider = provider
        self.endpointURL = endpointURL ?? provider.defaultBaseURL
        self.model = model ?? provider.defaultModel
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
    public let reproducible: Bool
    public let inCacheTree: Bool
    public let recentlyModified: Bool
    public let hasGitRepo: Bool

    public init(
        itemId: String,
        sanitizedPath: String,
        sizeMB: Int,
        fileCount: Int,
        daysSinceModified: Int,
        topChildren: [String],
        isOpenByProcess: Bool,
        hasGitRepo: Bool,
        reproducible: Bool = false,
        inCacheTree: Bool = false,
        recentlyModified: Bool = false
    ) {
        self.itemId = itemId
        self.sanitizedPath = sanitizedPath
        self.sizeMB = sizeMB
        self.fileCount = fileCount
        self.daysSinceModified = daysSinceModified
        self.topChildren = topChildren
        self.isOpenByProcess = isOpenByProcess
        self.hasGitRepo = hasGitRepo
        self.reproducible = reproducible
        self.inCacheTree = inCacheTree
        self.recentlyModified = recentlyModified
    }
}

public struct SanitizedPayload: Sendable, Equatable {
    public let items: [SanitizedGrayZoneItem]
    public let originalPathById: [String: String]
    public let blockedPathsCount: Int
    public let redactedSegmentsCount: Int
    /// Byte-exact UTF-8 JSON buffer that will be displayed in Payload Inspector AND sent verbatim to AI.
    public let exactJSONString: String

    init(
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
