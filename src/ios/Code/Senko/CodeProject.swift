import Foundation

/// An open Code project as its Senko chat sees it: the folder's id, its name, where it is on this device and where the
/// runtime sees it. Android twin: code/senko/CodeProject.kt.
struct CodeProject: Equatable {
    /// The library as the guest runtime sees it (`SenkoPaths.shared/Code`).
    static let guestLibrary = "/var/senko/shared/Code/"

    let id: CodeProjectID
    let title: String
    /// The project's folder on this device.
    let hostRoot: URL
    /// The folder inside the runtime, for a library project; nil for a bookmarked folder the runtime can't see.
    let guestRoot: String?

    init(recent: CodeRecent, hostRoot: URL) {
        id = recent.id
        title = recent.title
        self.hostRoot = hostRoot
        switch recent.location {
        case .library(let name): guestRoot = Self.guestLibrary + name
        case .bookmark: guestRoot = nil
        }
    }

    /// The project's chat: kind "code", the folder's id (uppercase, as `CodeProjectID` prints it) and the name, which is
    /// display only and taken fresh on every open.
    var documentRef: DocumentRef {
        DocumentRef(kind: CodeEditorHost.kind, id: id.raw.uuidString, name: title)
    }
}
