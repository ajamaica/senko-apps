import Foundation

enum URLBuilding {
    static func join(_ base: String, _ segments: String...) -> String {
        let origin = base.trimmingCharacters(in: .whitespacesAndNewlines)
        var pieces = segments
        var query: String?
        var fragment: String?
        if let last = pieces.popLast() {
            var path = last
            if let index = path.firstIndex(of: "#") {
                fragment = String(path[path.index(after: index)...])
                path = String(path[..<index])
            }
            if let index = path.firstIndex(of: "?") {
                query = String(path[path.index(after: index)...])
                path = String(path[..<index])
            }
            pieces.append(path)
        }
        let suffix = query.map { "?" + $0 } ?? ""
        let anchor = fragment.map { "#" + $0 } ?? ""
        let tail = mergedPath(pieces)
        guard !origin.isEmpty else { return tail + suffix + anchor }

        func fallback() -> String {
            var result = origin
            while result.hasSuffix("/") { result.removeLast() }
            let relative = tail.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !relative.isEmpty { result += "/" + relative }
            return result + suffix + anchor
        }

        guard var url = URLComponents(string: origin) else { return fallback() }
        var path = mergedPath([url.path] + pieces)
        if url.host != nil && !path.isEmpty && !path.hasPrefix("/") { path = "/" + path }
        url.path = path
        if let query {
            let addition = encodedQuery(query)
            let previous = url.percentEncodedQuery
            url.percentEncodedQuery = previous.map { $0.isEmpty ? addition : $0 + "&" + addition } ?? addition
        }
        if let fragment {
            url.percentEncodedFragment = encoded(fragment, allowed: .urlFragmentAllowed)
        }
        return url.string ?? fallback()
    }

    private static func mergedPath(_ parts: [String]) -> String {
        let slash = CharacterSet(charactersIn: "/")
        let nonempty = parts.filter { !$0.trimmingCharacters(in: slash).isEmpty }
        let joined = nonempty.map { $0.trimmingCharacters(in: slash) }.joined(separator: "/")
        return nonempty.first?.hasPrefix("/") == true ? "/" + joined : joined
    }

    private static func validEscapes(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        let hex: (UInt8) -> Bool = { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
        var index = 0
        while index < bytes.count {
            if bytes[index] == 37 {
                guard index + 2 < bytes.count, hex(bytes[index + 1]), hex(bytes[index + 2]) else { return false }
                index += 3
            } else { index += 1 }
        }
        return true
    }

    private static func encoded(_ text: String, allowed: CharacterSet) -> String {
        var validation = allowed
        validation.insert(charactersIn: "%")
        if validEscapes(text) && text.unicodeScalars.allSatisfy(validation.contains) { return text }
        var escaped = allowed
        escaped.remove(charactersIn: "%")
        return text.addingPercentEncoding(withAllowedCharacters: escaped) ?? ""
    }

    private static func encodedQuery(_ query: String) -> String {
        var validation = CharacterSet.urlQueryAllowed
        validation.insert(charactersIn: "%")
        if validEscapes(query) && query.unicodeScalars.allSatisfy(validation.contains) { return query }
        var component = CharacterSet.urlQueryAllowed
        component.remove(charactersIn: "&=+%")
        return query.split(separator: "&", omittingEmptySubsequences: false).map { pair in
            pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { String($0).addingPercentEncoding(withAllowedCharacters: component) ?? "" }.joined(separator: "=")
        }.joined(separator: "&")
    }
}
