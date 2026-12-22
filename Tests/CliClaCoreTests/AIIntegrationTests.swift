import XCTest
@testable import CliClaCore

private actor RequestLog {
    var requests: [URLRequest] = []
    func append(_ request: URLRequest) { requests.append(request) }
}

final class AIIntegrationTests: XCTestCase {
    private static let verdict = #"[{"itemId":"gz_001","suggestedRisk":"B","category":"Кэш","explanation":"Похоже на кэш.","consequence":"Повторная загрузка.","recommendedAction":"trash"}]"#

    private func dependencyFixture(locked: Bool) throws -> URL {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dependencies = project.appendingPathComponent("node_modules")
        try FileManager.default.createDirectory(at: dependencies, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: project.appendingPathComponent("package.json"))
        if locked { try Data("{}".utf8).write(to: project.appendingPathComponent("package-lock.json")) }
        return dependencies
    }

    func testProviderContractsAndCache() async throws {
        let fixture = try dependencyFixture(locked: true)
        defer { try? FileManager.default.removeItem(at: fixture.deletingLastPathComponent()) }
        for provider in AIProviderKind.allCases {
            let log = RequestLog()
            let client = AIProviderClient { request in
                await log.append(request)
                let body: [String: Any]
                switch provider {
                case .anthropic: body = ["content": [["text": Self.verdict]]]
                case .gemini: body = ["candidates": [["content": ["parts": [["text": Self.verdict]]]]]]
                default: body = ["choices": [["message": ["content": Self.verdict]]]]
                }
                return (try JSONSerialization.data(withJSONObject: body),
                        HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let analyzer = AIAnalyzer(cacheStore: ScanCacheStore(databasePath: ":memory:"), client: client)
            let node = ScannedNode(path: fixture.path, name: "node_modules", allocatedBytes: 123,
                                   fileCount: 1, directoryCount: 1, isDirectory: true, lastModified: Date())
            let payload = PrivacySanitizer().buildPayload(nodes: [node])
            var config = AIConfig(provider: provider, apiKey: provider == .localEndpoint ? "" : "test-only", isEnabled: true)
            for attempt in 0..<3 {
                if attempt == 2 { config.model = "other" }
                let results = try await analyzer.classify(payload: payload, nodesByPath: [node.path: node],
                                                         contextsByPath: [:], config: config)
                XCTAssertEqual(results.map(\.path), [node.path])
                XCTAssertEqual(results.first?.risk, .review)
                XCTAssertEqual(results.first?.isBlockedBySafety, false)
                XCTAssertEqual(results.first?.isSelected, false)
            }
            let requests = await log.requests
            XCTAssertEqual(requests.count, 2)
            let request = try XCTUnwrap(requests.first)
            XCTAssertFalse(request.url!.absoluteString.contains("test-only"))
            typealias Object = [String: Any]
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? Object)
            let sent: String?
            if provider == .gemini {
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "test-only")
                let parts = (body["contents"] as? [Object])?.first?["parts"] as? [Object]
                sent = parts?.first?["text"] as? String
            } else {
                sent = (body["messages"] as? [Object])?.last?["content"] as? String
            }
            XCTAssertEqual(sent.map { Data($0.utf8) }, Data(payload.exactJSONString.utf8))
        }
    }

    func testCredentialBoundary() throws {
        let config = AIConfig(provider: .gemini, apiKey: "test-only", isEnabled: true)
        let data = try JSONEncoder().encode(config)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("test-only"))
        XCTAssertEqual(try JSONDecoder().decode(AIConfig.self, from: data).apiKey, "")
        for provider in AIProviderKind.allCases {
            let unsafe = AIConfig(provider: provider, endpointURL: "https://example.invalid", apiKey: "test-only", isEnabled: true)
            XCTAssertThrowsError(try AIProviderClient().request(json: "[]", config: unsafe))
        }
    }

    func testUnexpectedIDsAndServerErrorsRejected() async throws {
        for code in [200, 302, 401, 429, 500] {
            let client = AIProviderClient { request in
                let content = Self.verdict.replacingOccurrences(of: "gz_001", with: "unexpected")
                let body = ["choices": [["message": ["content": content]]]]
                return (try JSONSerialization.data(withJSONObject: body),
                        HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
            }
            let analyzer = AIAnalyzer(cacheStore: ScanCacheStore(databasePath: ":memory:"), client: client)
            do {
                try await analyzer.checkConnection(config: AIConfig(provider: .localEndpoint, isEnabled: true))
                XCTFail("Should reject response")
            } catch {
                XCTAssertTrue(error is AIAnalyzer.AIError)
                XCTAssertFalse(error.localizedDescription.contains("unexpected"))
            }
        }
    }
}

extension AIIntegrationTests {
    func testProviderSwitchClearsKeyAndResetsEndpoint() {
        var config = AIConfig(provider: .openRouter, apiKey: "test-only", isEnabled: true)
        config.provider = .localEndpoint
        XCTAssertEqual(config.apiKey, "")
        XCTAssertEqual(config.endpointURL, AIProviderKind.localEndpoint.defaultBaseURL)
        config.apiKey = "test-only"
        config.endpointURL = "http://localhost:9000/v1/chat/completions"
        XCTAssertEqual(config.apiKey, "")
    }

    func testKeepIsBindingAndCachePreservesID() async throws {
        let log = RequestLog()
        let client = AIProviderClient { request in
            await log.append(request)
            let content = Self.verdict.replacingOccurrences(of: "trash", with: "keep")
            let body = ["choices": [["message": ["content": content]]]]
            return (try JSONSerialization.data(withJSONObject: body),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let analyzer = AIAnalyzer(cacheStore: ScanCacheStore(databasePath: ":memory:"), client: client)
        let node = ScannedNode(path: "/tmp/example", name: "example", allocatedBytes: 123, fileCount: 1,
                               directoryCount: 1, isDirectory: true, lastModified: Date())
        let payload = PrivacySanitizer().buildPayload(nodes: [node])
        for _ in 0..<2 {
            let findings = try await analyzer.classify(payload: payload, nodesByPath: [node.path: node],
                contextsByPath: [:], config: AIConfig(provider: .localEndpoint, isEnabled: true))
            XCTAssertEqual(findings.first?.risk, .personal)
            XCTAssertEqual(findings.first?.isBlockedBySafety, true)
        }
        let requests = await log.requests
        XCTAssertEqual(requests.count, 1)
    }
}

extension AIIntegrationTests {
    func testUnsupportedTrashVerdictBlockedOnNetworkAndCache() async throws {
        let client = AIProviderClient { request in
            let body = ["choices": [["message": ["content": Self.verdict]]]]
            return (try JSONSerialization.data(withJSONObject: body),
                    HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let analyzer = AIAnalyzer(cacheStore: ScanCacheStore(databasePath: ":memory:"), client: client)
        let fixture = try dependencyFixture(locked: false)
        defer { try? FileManager.default.removeItem(at: fixture.deletingLastPathComponent()) }
        let node = ScannedNode(path: fixture.path, name: "node_modules", allocatedBytes: 123,
                               fileCount: 1, directoryCount: 1, isDirectory: true, lastModified: Date())
        let payload = PrivacySanitizer().buildPayload(nodes: [node])
        XCTAssertEqual(payload.items.first?.reproducible, false)
        for _ in 0..<2 {
            let findings = try await analyzer.classify(payload: payload, nodesByPath: [node.path: node],
                contextsByPath: [:], config: AIConfig(provider: .localEndpoint, isEnabled: true))
            XCTAssertEqual(findings.first?.risk, .personal)
            XCTAssertEqual(findings.first?.isBlockedBySafety, true)
        }
    }
}
