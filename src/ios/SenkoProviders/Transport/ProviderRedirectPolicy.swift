import Foundation

/// The redirect rule of every provider request: a redirect is followed only to
/// the same origin (same host, scheme and port, a missing port being the
/// scheme's default), or from `http` to `https` on the same host, from the
/// default port to the default port or on the same explicit other port.
/// Anything else is refused, and the redirect response itself is the answer,
/// which the providers turn into a message naming the target host: a
/// provider's credential headers (`Authorization`, `x-api-key`,
/// `x-goog-api-key`, `api-key` and others) would otherwise be sent on to the
/// other host.
final class ProviderRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = ProviderRedirectPolicy()

    static func defaultPort(_ scheme: String) -> Int? {
        switch scheme {
        case "http", "ws": 80
        case "https", "wss": 443
        default: nil
        }
    }

    static func allows(from: URL, to: URL) -> Bool {
        guard let fromHost = from.host?.lowercased(), let toHost = to.host?.lowercased(), fromHost == toHost,
              let fromScheme = from.scheme?.lowercased(), let toScheme = to.scheme?.lowercased() else { return false }
        let fromPort = from.port ?? defaultPort(fromScheme), toPort = to.port ?? defaultPort(toScheme)
        if fromScheme == toScheme { return fromPort == toPort }
        guard fromScheme == "http", toScheme == "https" else { return false }
        return (fromPort == 80 && toPort == 443) || (fromPort != 80 && fromPort != nil && fromPort == toPort)
    }

    /// The host a refused redirect named, for the message the user sees.
    static func refusedTarget(_ response: URLResponse?) -> String? {
        guard let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location") else { return nil }
        let target = URL(string: location, relativeTo: http.url)?.absoluteURL
        return target?.host ?? String(location.prefix(100))
    }

    static func message(target: String) -> String {
        String(format: AppLocalized("The server redirected to %@. Update the base address in the provider's settings."),
               SecretRedaction.errorText(target, cap: 100))
    }

    /// The error for a redirect response the rule refused, or nil.
    static func refusal(_ response: URLResponse?) -> LLMError? {
        refusedTarget(response).map { .providerError(message: message(target: $0)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = response.url ?? task.currentRequest?.url, let to = request.url,
              Self.allows(from: from, to: to) else { return completionHandler(nil) }
        completionHandler(request)
    }
}

/// A redirect the rule refused, thrown where an SDK maps errors itself.
struct ProviderRedirectRefused: LocalizedError {
    let target: String
    var errorDescription: String? { ProviderRedirectPolicy.message(target: target) }
}
