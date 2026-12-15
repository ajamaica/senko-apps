import Foundation

@MainActor enum WebAppPathResolver {
    struct Resolved {
        let htmlURL: URL
        let readAccessRoot: URL
    }

    static func resolve(_ shortcut: WebAppShortcut) throws -> Resolved {
        let root: URL
        let readRoot: URL
        switch shortcut.pathScope {
        case .sessionAttachment, .sessionWorkspace:
            guard let session = shortcut.scopeContext, SenkoFsRouter.isValidSession(session) else { throw failure(0) }
            root = SenkoPaths.session(session, shortcut.pathScope == .sessionAttachment ? "attachments" : "workspace")
            readRoot = root.deletingLastPathComponent()
        case .shared:
            root = SenkoPaths.shared
            readRoot = root
        case .mount:
            guard let context = shortcut.scopeContext, let id = UUID(uuidString: context) else { throw failure(0) }
            guard let mounted = MountedFoldersManager.shared.resolvedURL(for: id) else { throw failure(1) }
            root = mounted
            readRoot = mounted
        }
        let canonical = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = root.appendingPathComponent(shortcut.htmlPath).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path == canonical.path || file.path.hasPrefix(canonical.path + "/") else { throw failure(3) }
        guard FileManager.default.fileExists(atPath: file.path) else { throw failure(2) }
        return Resolved(htmlURL: file, readAccessRoot: readRoot.standardizedFileURL.resolvingSymlinksInPath())
    }

    private static func failure(_ code: Int) -> NSError {
        // Preserve the diagnostic domain exposed by the existing resolver.
        NSError(domain: String(reflecting: Self.self) + ".ResolveError", code: code)
    }
}
