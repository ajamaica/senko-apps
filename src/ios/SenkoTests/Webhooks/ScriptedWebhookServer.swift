import XCTest
@testable import Senko

/// A backend that answers a fixed list of calls in order and records what was asked.
@MainActor
final class ScriptedWebhookServer {
    enum Step {
        case reply(Int, Any?)
        case error(URLError)

        static func failure(_ status: Int, _ code: String) -> Step {
            .reply(status, ["error": ["code": code, "message": "No."]])
        }
    }

    private var steps: [Step]
    private(set) var requests: [URLRequest] = []
    /// The `forceRefresh` of every token asked for.
    private(set) var forced: [Bool] = []
    var tokenError: Error?

    init(_ steps: [Step]) { self.steps = steps }

    var sent: [String] { requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } }

    func body(_ index: Int) -> NSDictionary? {
        requests[index].httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? NSDictionary
    }

    var backend: WebhookBackend {
        WebhookBackend(dependencies: .init(
            prepareBackend: {},
            baseURL: { URL(string: "https://api.example") },
            accessToken: { forceRefresh in
                if let error = self.tokenError { throw error }
                self.forced.append(forceRefresh)
                return "token-\(self.forced.count)"
            },
            send: { try self.answer($0) }))
    }

    private func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard !steps.isEmpty else {
            XCTFail("Unexpected call \(sent.last ?? "")")
            throw URLError(.badServerResponse)
        }
        switch steps.removeFirst() {
        case .error(let error): throw error
        case .reply(let status, let json):
            let data = try json.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: nil)!
            return (data, response)
        }
    }
}
