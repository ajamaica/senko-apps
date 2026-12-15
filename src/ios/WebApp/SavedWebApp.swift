// Reconstructed from frozen public contracts and native observations.
import Foundation

enum WebAppPathScope: String, Codable, CaseIterable {
    case sessionAttachment = "session_attachment"
    case sessionWorkspace = "session_workspace"
    case shared = "shared"
    case mount = "mount"
}

enum WebAppIconRef: Equatable {
    case preset(String)
    case file(String)
    case htmlExtracted

    var encoded: String {
        switch self {
        case .htmlExtracted:
            return "html"
        case .preset(let name):
            return "preset:" + name
        case .file(let path):
            return "file:" + path
        }
    }
}

struct WebAppShortcut: Identifiable, Equatable {
    var id: String
    var htmlPath: String
    var pathScope: WebAppPathScope
    var scopeContext: String?
    var title: String
    var iconRef: WebAppIconRef
    var iconCachePath: String?
    var createdAt: Date
    var sourceSessionId: String?

    init(id: String = UUID().uuidString, htmlPath: String, pathScope: WebAppPathScope,
         scopeContext: String? = nil, title: String, iconRef: WebAppIconRef,
         iconCachePath: String? = nil, createdAt: Date = Date(), sourceSessionId: String? = nil) {
        self.id = id
        self.htmlPath = htmlPath
        self.pathScope = pathScope
        self.scopeContext = scopeContext
        self.title = title
        self.iconRef = iconRef
        self.iconCachePath = iconCachePath
        self.createdAt = createdAt
        self.sourceSessionId = sourceSessionId
    }
}
