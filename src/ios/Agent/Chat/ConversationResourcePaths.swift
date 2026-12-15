import Foundation

/// Try the ordinary decoded filename before a historical extra-encoded spelling.
enum SenkoURLPathDecoding {
    static func subPathCandidates(for url: URL) -> [String] {
        var path = url.path
        if path.first == "/" { path.removeFirst() }
        guard let decoded = path.removingPercentEncoding, decoded != path else { return [path] }
        return [path, decoded]
    }
}
