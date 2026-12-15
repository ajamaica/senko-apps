import Foundation
import WebKit

struct WebLoadError: Equatable {
    let title: String
    let message: String
    let systemImage: String
    let failedURL: URL?

    init?(error: Error, failedURL hint: URL? = nil) {
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return nil }
        if failure.domain == WKError.errorDomain && failure.code == 102 { return nil }
        let url = failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? hint
        let host = url?.host
        func hostCopy(_ format: String.LocalizationValue, fallback: String.LocalizationValue) -> String {
            guard let host, !host.isEmpty else { return AppLocalized(fallback) }
            return String(format: AppLocalized(format), host)
        }
        let content: (String, String, String)
        switch WebFailureCategory(failure) {
        case .missingServer:
            content = (AppLocalized("Cannot Open Page"),
                       hostCopy("Senko can’t open the page because it can’t find the server “%@”.", fallback: "Senko can’t open the page because it can’t find the server."),
                       "wifi.exclamationmark")
        case .unreachableServer:
            content = (AppLocalized("Cannot Open Page"), AppLocalized("Senko can’t open the page because it can’t connect to the server."), "wifi.exclamationmark")
        case .offline:
            content = (AppLocalized("You Are Not Connected to the Internet"), AppLocalized("The page couldn’t load because you’re not connected to the internet."), "wifi.slash")
        case .timeout:
            content = (AppLocalized("The Connection Timed Out"), hostCopy("The server “%@” took too long to respond.", fallback: "The server took too long to respond."), "clock.badge.exclamationmark")
        case .identity:
            content = (AppLocalized("This Connection Is Not Private"), hostCopy("Senko can’t verify the identity of the server “%@”.", fallback: "Senko can’t verify the identity of the server."), "lock.slash")
        case .address:
            content = (AppLocalized("Cannot Open Page"), AppLocalized("The address isn’t valid."), "exclamationmark.triangle")
        case .other:
            content = (AppLocalized("Cannot Open Page"), hostCopy("A problem occurred loading “%@”.", fallback: "A problem occurred while loading this page."), "exclamationmark.triangle")
        }
        title = content.0
        message = content.1
        systemImage = content.2
        failedURL = url
    }
}

private enum WebFailureCategory {
    case missingServer, unreachableServer, offline, timeout, identity, address, other

    init(_ error: NSError) {
        guard error.domain == NSURLErrorDomain else { self = .other; return }
        switch error.code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: self = .missingServer
        case NSURLErrorCannotConnectToHost: self = .unreachableServer
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
             NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed: self = .offline
        case NSURLErrorTimedOut: self = .timeout
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired: self = .identity
        case NSURLErrorUnsupportedURL, NSURLErrorBadURL: self = .address
        default: self = .other
        }
    }
}
