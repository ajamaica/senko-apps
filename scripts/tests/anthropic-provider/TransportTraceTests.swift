import Foundation
import SwiftAnthropic
import XCTest
@testable import Senko

@MainActor
final class TransportTraceTests: XCTestCase {
    func testOAuthHTTPFailureFinishesTheAgentTrace() async throws {
        AgentRequestTrace.shared.reset()
        defer { CharHTTPStub.deactivate(); AgentRequestTrace.shared.reset() }
        nonisolated(unsafe) let client = OAuthHTTPClient(tokenProvider: { "token" })
        let request = HTTPRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, method: .post,
            headers: ["Content-Type": "application/json"], body: Data("{}".utf8))
        CharHTTPStub.activate([.json(401, #"{"error":{"message":"expired"}}"#)])
        _ = try await client.data(for: request)
        XCTAssertEqual(AgentRequestTrace.shared.recordedStatuses.last, 401)
        XCTAssertTrue(AgentRequestTrace.shared.finishedErrors.contains { $0 != nil })
    }
}
