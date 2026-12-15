import Foundation

struct MountedFolderEntry: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    let sourceDisplayName: String
    var bookmark: Data
    let createdAt: Date
    var isWritable: Bool
    var userAllowWrite: Bool
    var effectiveWritable: Bool { isWritable && userAllowWrite }
    init(id: UUID,name: String,sourceDisplayName: String,bookmark: Data,createdAt: Date,isWritable: Bool,userAllowWrite: Bool) {
        self.id = id;self.name = name;self.sourceDisplayName = sourceDisplayName;self.bookmark = bookmark
        self.createdAt = createdAt;self.isWritable = isWritable;self.userAllowWrite = userAllowWrite
    }
    private enum CodingKeys: String,CodingKey { case id,name,sourceDisplayName,bookmark,createdAt,isWritable,userAllowWrite }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self,forKey: .id)
        name = try values.decode(String.self,forKey: .name)
        sourceDisplayName = try values.decode(String.self,forKey: .sourceDisplayName)
        bookmark = try values.decode(Data.self,forKey: .bookmark)
        createdAt = try values.decode(Date.self,forKey: .createdAt)
        isWritable = try values.decodeIfPresent(Bool.self,forKey: .isWritable) ?? true
        userAllowWrite = try values.decodeIfPresent(Bool.self,forKey: .userAllowWrite) ?? true
    }
    static func isValidMountName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed != "." && trimmed != ".." && !trimmed.contains("/") && !trimmed.contains("\0")
    }
}

enum MountActivationState: Equatable {
    case active(resolvedURL: URL),stale,permissionDenied,failed(String),contentsUnavailable
}
func mountedFolderStatus(_ entry: MountedFolderEntry,state: MountActivationState?) -> String {
    let key: String
    switch state {
    case nil: key = "Connecting…"
    case .stale: key = "Reconnect needed"
    case .permissionDenied: key = "Access denied"
    case .failed: key = "Unavailable"
    case .contentsUnavailable: key = "Contents unavailable"
    case .active: key = !entry.isWritable ? "Source is read-only" : entry.userAllowWrite ? "Can edit" : "Locked"
    }
    return Bundle.main.localizedString(forKey: key,value: key,table: nil)
}
