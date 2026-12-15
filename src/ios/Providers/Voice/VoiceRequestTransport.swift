import Foundation

/// Instance-owned I/O boundary. A line consumer returns false at the stream terminator;
/// the live transport stops reading there instead of buffering the remaining response.
struct VoiceRequestTransport {
    let data: (URLRequest) async throws -> (Data, URLResponse)
    let lines: (URLRequest, (String) -> Bool) async throws -> Void

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: ProviderRedirectPolicy.shared, delegateQueue: nil)
    }()

    static let live = VoiceRequestTransport(
        data: { try await session.data(for: $0) },
        lines: { request, consume in
            let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: ProviderRedirectPolicy.shared)
            guard let http = response as? HTTPURLResponse else {
                throw VoiceProviderError.parseError("Non-HTTP response")
            }
            if !(200..<300).contains(http.statusCode) {
                var body = Data()
                for try await byte in bytes {
                    body.append(byte)
                    if body.count >= ProviderErrorText.readLimit { break }
                }
                try validate(response, body: body)
            }
            for try await line in bytes.lines {
                if !consume(line) { break }
            }
        }
    )

    static func validate(_ response: URLResponse, body: Data) throws {
        if let refusal = ProviderRedirectPolicy.refusal(response) { throw refusal }
        guard let http = response as? HTTPURLResponse else {
            throw VoiceProviderError.parseError("Non-HTTP response")
        }
        switch http.statusCode {
        case 200..<300: return
        case 401, 403: throw VoiceProviderError.authError
        default: throw VoiceProviderError.httpError(http.statusCode, body)
        }
    }
}
