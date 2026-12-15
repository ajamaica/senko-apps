import Foundation
import Combine
import Security

private let environmentStorageLog = AppLogger(category: "EnvVarStore")

struct EnvVarEntry: Identifiable, Codable {
    let id: String
    var key: String
    var createdAt: Date
    var note: String

    init(id: String = UUID().uuidString, key: String, createdAt: Date = Date(), note: String = "") {
        self.id = id
        self.key = key
        self.createdAt = createdAt
        self.note = note
    }

    private enum CodingKeys: String, CodingKey { case id, key, createdAt, note }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        key = try fields.decode(String.self, forKey: .key)
        createdAt = try fields.decode(Date.self, forKey: .createdAt)
        note = (try? fields.decode(String.self, forKey: .note)) ?? ""
    }
}

enum EnvironmentVariableDisk {
    static var location: URL {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("env-vars.json")
    }

    static func read() -> [EnvVarEntry] {
        guard let data = try? Data(contentsOf: location),
              let decoded = try? JSONDecoder().decode([EnvVarEntry].self, from: data) else { return [] }
        return decoded
    }

    static func write(_ entries: [EnvVarEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: location, options: .atomic)
    }
}

private enum EnvironmentCredential {
    static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.usesenko.app.envvar", kSecAttrAccount as String: key]
    }

    static func read(_ key: String) -> String? {
        var request = query(key)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecAttrSynchronizable as String] = true
        var value: CFTypeRef?
        var status = SecItemCopyMatching(request as CFDictionary, &value)
        if status != errSecSuccess {
            request.removeValue(forKey: kSecAttrSynchronizable as String)
            status = SecItemCopyMatching(request as CFDictionary, &value)
        }
        guard status == errSecSuccess, let bytes = value as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String, key: String) -> Bool {
        var request = query(key)
        request[kSecAttrSynchronizable as String] = true
        let changes: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(request.merging(changes) { _, new in new } as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            environmentStorageLog.error("Keychain save failed for \(key): OSStatus \(status) — prior value left intact")
            return false
        }
        request[kSecAttrSynchronizable as String] = false
        SecItemDelete(request as CFDictionary)
        return true
    }

    static func delete(_ key: String) {
        var request = query(key)
        SecItemDelete(request as CFDictionary)
        request[kSecAttrSynchronizable as String] = true
        SecItemDelete(request as CFDictionary)
    }
}

@MainActor
final class EnvVarStore: ObservableObject {
    static let shared = EnvVarStore()
    @Published private(set) var entries: [EnvVarEntry]

    init() {
        entries = EnvironmentVariableDisk.read()
        let migration = "cloudSync.envVar.legacyV2RecordDeleted"
        if !UserDefaults.standard.bool(forKey: migration) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                for entry in self.entries {
                    await ChatStore.shared.markDirty(recordType: "EnvVarItem", recordId: entry.id)
                }
                await ChatStore.shared.markDirty(recordType: "EnvVar", recordId: "env-vars", operation: "delete")
                UserDefaults.standard.set(true, forKey: migration)
                environmentStorageLog.info("[EnvVarStore] legacy EnvVarV2 cleanup scheduled (\(self.entries.count) entries re-emitted as EnvVarItem)")
            }
        }
    }

    func reloadFromDisk() { entries = EnvironmentVariableDisk.read() }

    func markAllEntriesDirty() {
        for entry in entries { mark(entry.id) }
    }

    nonisolated static func loadValueSync(forKey key: String) -> String? { EnvironmentCredential.read(key) }
    nonisolated static func saveValueSync(_ value: String, forKey key: String) { EnvironmentCredential.write(value, key: key) }
    nonisolated static func deleteValueSync(forKey key: String) { EnvironmentCredential.delete(key) }

    nonisolated static let keyRegex = #/[A-Za-z][A-Za-z0-9_]*/#

    static func isValidKey(_ key: String) -> Bool {
        key.wholeMatch(of: keyRegex) != nil
    }

    func add(key: String, value: String, note: String = "") {
        let name = normalized(key)
        guard Self.isValidKey(name) else { return }
        guard !entries.contains(where: { $0.key == name }) else {
            environmentStorageLog.warning("Duplicate env var key: \(name)")
            return
        }
        guard EnvironmentCredential.write(sanitized(value), key: name) else {
            environmentStorageLog.error("Add env var aborted — Keychain write failed for \(name)")
            return
        }
        let entry = EnvVarEntry(key: name, note: note)
        entries.append(entry)
        persistAndMark(entry.id)
        environmentStorageLog.info("Added env var: \(name)")
    }

    func update(id: String, key: String, value: String, note: String? = nil) {
        let name = normalized(key)
        guard Self.isValidKey(name), let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let previous = entries[index].key
        if previous != name {
            guard !entries.contains(where: { $0.key == name }) else {
                environmentStorageLog.warning("Cannot rename to duplicate key: \(name)")
                return
            }
        }
        guard EnvironmentCredential.write(sanitized(value), key: name) else {
            environmentStorageLog.error("Update env var aborted — Keychain write failed for \(name)")
            return
        }
        // Keep the previous account usable until the destination is committed.
        if previous != name { EnvironmentCredential.delete(previous) }
        entries[index].key = name
        if let note { entries[index].note = note }
        persistAndMark(id)
        environmentStorageLog.info("Updated env var: \(name)")
    }

    func updateNote(id: String, note: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].note = note
        persistAndMark(id)
    }

    func delete(id: String) {
        guard let entry = entry(id: id) else { return }
        entries.removeAll { $0.id == id }
        EnvironmentCredential.delete(entry.key)
        persistAndMark(id, operation: "delete")
        environmentStorageLog.info("Deleted env var: \(entry.key)")
    }

    func value(forKey key: String) -> String? { EnvironmentCredential.read(key) }
    func entry(id: String) -> EnvVarEntry? { entries.first { $0.id == id } }

    func applyRemoteItem(id: String, key: String, value: String, note: String, createdAt: Date, updatedAt: Date) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            let previous = entries[index].key
            if !value.isEmpty {
                guard saveRemote(value, key: key, id: id) else { return }
                if previous != key { EnvironmentCredential.delete(previous) }
            } else if previous != key, let oldValue = EnvironmentCredential.read(previous) {
                guard saveRemote(oldValue, key: key, id: id) else { return }
                EnvironmentCredential.delete(previous)
            }
            entries[index].key = key
            entries[index].note = note
            entries[index].createdAt = min(entries[index].createdAt, createdAt)
            environmentStorageLog.info("[EnvVarStore] applyRemoteItem UPDATE id=\(id) key=\(key)")
        } else {
            if !value.isEmpty, !saveRemote(value, key: key, id: id) { return }
            entries.append(EnvVarEntry(id: id, key: key, createdAt: createdAt, note: note))
            environmentStorageLog.info("[EnvVarStore] applyRemoteItem INSERT id=\(id) key=\(key)")
        }
        EnvironmentVariableDisk.write(entries)
    }

    func applyRemoteDeletion(id: String) {
        guard let entry = entry(id: id) else { return }
        entries.removeAll { $0.id == id }
        EnvironmentCredential.delete(entry.key)
        EnvironmentVariableDisk.write(entries)
        environmentStorageLog.info("[EnvVarStore] applyRemoteDeletion id=\(id) key=\(entry.key)")
    }

    nonisolated func allAsDict() -> [String: String] {
        var result = [String: String]()
        for entry in EnvironmentVariableDisk.read() {
            if let value = EnvironmentCredential.read(entry.key) { result[entry.key] = value }
        }
        return result
    }

    private func normalized(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
    private func saveRemote(_ value: String, key: String, id: String) -> Bool {
        guard EnvironmentCredential.write(value, key: key) else {
            environmentStorageLog.error("[EnvVarStore] applyRemoteItem aborted id=\(id) key=\(key): Keychain write failed")
            return false
        }
        return true
    }
    private func sanitized(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value == 9 || (32...126).contains($0.value) }))
    }
    private func persistAndMark(_ id: String, operation: String = "upsert") {
        EnvironmentVariableDisk.write(entries)
        mark(id, operation: operation)
    }
    private func mark(_ id: String, operation: String = "upsert") {
        Task { await ChatStore.shared.markDirty(recordType: "EnvVarItem", recordId: id, operation: operation) }
    }
}
