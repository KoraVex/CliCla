import XCTest
import CliClaCore
@testable import CliClaApp

final class AIKeychainTests: XCTestCase {
    func testLoadOnlyEnabledCloudProviderOnDemand() throws {
        let saved = AIConfig(provider: .gemini, isEnabled: true)
        var calls = [AIProviderKind]()
        func lookup(_ provider: AIProviderKind) throws -> String {
            calls.append(provider)
            return "fixture"
        }
        XCTAssertEqual(try AIKeychain.forRequest(saved, loadKey: lookup).apiKey, "fixture")
        XCTAssertTrue(saved.apiKey.isEmpty)
        for config in [AIConfig(provider: .gemini), AIConfig(provider: .localEndpoint, isEnabled: true),
                       AIConfig(provider: .gemini, apiKey: "typed", isEnabled: true)] {
            XCTAssertEqual(try AIKeychain.forRequest(config, loadKey: lookup), config)
        }
        XCTAssertEqual(calls, [.gemini])
    }
}
