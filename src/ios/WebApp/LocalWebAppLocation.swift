import Foundation

@MainActor enum WebAppPathClassifier {
    struct Classified {
        let scope: WebAppPathScope
        let scopeContext: String?
        let htmlPath: String
    }

    static func classify(hostURL: URL) -> Classified? {
        let path = hostURL.standardizedFileURL.path
        func relative(to root: URL) -> String? {
            let prefix = root.standardizedFileURL.path + "/"
            guard path.hasPrefix(prefix) else { return nil }
            let value = String(path.dropFirst(prefix.count))
            return value.isEmpty ? nil : value
        }
        if let path = relative(to: SenkoPaths.sessionsRoot) {
            let parts = path.split(separator: "/", maxSplits: 2)
            if parts.count == 3 {
                let scope: WebAppPathScope?
                switch parts[1] {
                case "attachments": scope = .sessionAttachment
                case "workspace": scope = .sessionWorkspace
                default: scope = nil
                }
                if let scope { return Classified(scope: scope, scopeContext: String(parts[0]), htmlPath: String(parts[2])) }
            }
        }
        if let path = relative(to: SenkoPaths.shared) { return Classified(scope: .shared, scopeContext: nil, htmlPath: path) }
        for entry in MountedFoldersManager.shared.entries {
            guard let root = MountedFoldersManager.shared.resolvedURL(for: entry.id), let path = relative(to: root) else { continue }
            return Classified(scope: .mount, scopeContext: entry.id.uuidString, htmlPath: path)
        }
        return nil
    }
}
