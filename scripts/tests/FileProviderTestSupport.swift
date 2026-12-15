import Foundation

// Platform dependencies for the standalone FileProviderCore test target.
// Every fixture gets its own provider root and snapshot storage directory.
enum FileProviderExtension {
    static var providerRoot = URL(fileURLWithPath: "/private/tmp/unused-provider-root")
    static let topLevelSubdirs = ["memory", "skills", "shared"]
}

enum SharedFolderVisibility {
    static let allFolderNames = ["memory", "skills", "shared"]
    static var visibleFolderNames = Set(allFolderNames)
}

enum FPSyncTraceLog {
    static func log(_ message: String) {}
}
