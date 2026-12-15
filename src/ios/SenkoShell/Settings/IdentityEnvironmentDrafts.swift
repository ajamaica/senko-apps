import Foundation

struct SoulIdentityDraft {
    var draft: SoulFile
    private var baseline: SoulFile
    init(file: SoulFile) { draft = file;baseline = file }
    var saveValue: SoulFile {
        var file = draft
        file.metadata.name = file.metadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return file
    }
    var isDirty: Bool { saveValue != baseline }
    mutating func load(_ file: SoulFile) { self = Self(file: file) }
    mutating func save(using write: (SoulFile) throws -> Void) throws {
        let file = saveValue
        try write(file)
        baseline = file
    }
}

func normalizeIdentityEmoji(_ input: String) -> String {
    for character in input.reversed() {
        let scalars = character.unicodeScalars
        if scalars.contains(where: { $0.properties.isEmojiPresentation }) ||
            (scalars.count > 1 && scalars.contains(where: { $0.properties.isEmoji })) {
            return String(character)
        }
    }
    return ""
}

struct EnvVarDraft: Identifiable, Equatable {
    let id: String
    let entryID: String?
    var key: String
    var value: String
    var note: String
    init(entryID: String? = nil, key: String = "", value: String = "", note: String = "") {
        self.entryID = entryID;self.id = entryID ?? UUID().uuidString
        self.key = key;self.value = value;self.note = note
    }
    var isEditing: Bool { entryID != nil }
    @MainActor var isValid: Bool { EnvVarStore.isValidKey(key) }
    func save(add: (String,String,String) -> Void, update: (String,String,String,String) -> Void) {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let entryID { update(entryID,key,value,trimmedNote) }
        else { add(key,value,trimmedNote) }
    }
}

enum EnvVarLinkAction: Equatable {
    case none
    case add(EnvVarDraft)
    case fill(id: String, key: String, value: String)
    case replace(id: String, key: String, value: String)
    @MainActor static func resolve(_ pending: DeepLinkCoordinator.EnvVarCreate,
                                  entries: [EnvVarEntry], value: (String) -> String?) -> Self {
        let normalized = pending.key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let entry = entries.first(where: { $0.key == normalized }) else {
            return .add(.init(key: pending.key, value: pending.value, note: pending.note))
        }
        let current = value(entry.key) ?? ""
        if current.isEmpty { return .fill(id: entry.id,key: entry.key,value: pending.value) }
        if current == pending.value { return .none }
        return .replace(id: entry.id,key: entry.key,value: pending.value)
    }
}
