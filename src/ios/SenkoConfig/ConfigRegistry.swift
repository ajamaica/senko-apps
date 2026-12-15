import Foundation

/// A dynamic set of children (providers, models, …) addressed as
/// `<base>.<childId>.<leaf>`, with optional add (`<base>.add`) and remove
/// (`<base>.remove`) operations.
@MainActor
final class ConfigCollection {
    let base: String
    let displayName: String
    /// Risk shown on add and remove rows.
    let risk: ConfigRisk
    /// nil when the collection accepts adds; otherwise the `permission_denied` reason.
    let addDenial: String?
    /// nil when the collection accepts removes; otherwise the `permission_denied` reason.
    let removeDenial: String?

    private let listIds: @MainActor () -> [String]
    private let buildFields: @MainActor (String) -> [ConfigField]
    private let performAdd: @MainActor (ConfigValue) throws -> String
    private let performRemove: @MainActor (String) throws -> Void

    init(base: String, displayName: String, risk: ConfigRisk = .sensitive,
         addDenial: String? = nil, removeDenial: String? = nil,
         ids: @escaping @MainActor () -> [String],
         fields: @escaping @MainActor (String) -> [ConfigField],
         add: @escaping @MainActor (ConfigValue) throws -> String = { _ in throw ConfigError.permissionDenied("not addable") },
         remove: @escaping @MainActor (String) throws -> Void = { _ in throw ConfigError.permissionDenied("not removable") }) {
        self.base = base
        self.displayName = displayName
        self.risk = risk
        self.addDenial = addDenial
        self.removeDenial = removeDenial
        self.listIds = ids
        self.buildFields = fields
        self.performAdd = add
        self.performRemove = remove
    }

    /// Current child ids. Duplicates (a corrupt store) are collapsed.
    var childIds: [String] {
        var seen = Set<String>()
        return listIds().filter { seen.insert($0).inserted }
    }

    func contains(_ childId: String) -> Bool { childIds.contains(childId) }

    func fields(for childId: String) -> [ConfigField] { buildFields(childId) }

    /// Validates and applies an add payload, returning the new child id.
    func add(_ payload: ConfigValue) throws -> String {
        if let addDenial { throw ConfigError.permissionDenied(addDenial) }
        return try performAdd(payload)
    }

    func remove(_ childId: String) throws {
        if let removeDenial { throw ConfigError.permissionDenied(removeDenial) }
        try performRemove(childId)
    }

    /// The child id addressed by `rest` (the path after `<base>.`), choosing the
    /// longest known id so ids that contain dots (`p/gpt-4.1`) resolve.
    func childId(inPathRemainder rest: String) -> String? {
        childIds.filter { rest.hasPrefix($0 + ".") }.max { $0.count < $1.count }
    }
}

/// Every field and collection `senko-config` can address.
@MainActor
final class ConfigRegistry {
    static let shared = ConfigRegistry()

    private(set) var flatFields: [String: ConfigField] = [:]
    private(set) var collections: [String: ConfigCollection] = [:]
    private var builtinsRegistered = false

    func register(_ field: ConfigField) { flatFields[field.path] = field }
    func register(_ collection: ConfigCollection) { collections[collection.base] = collection }

    /// Registers the built-in fields and collections once. Later calls do nothing.
    func registerBuiltinsIfNeeded() {
        guard !builtinsRegistered else { return }
        builtinsRegistered = true
        ConfigBuiltins.registerAll(in: self)
    }

    /// The flat field or collection child field at `path`, or nil.
    func resolve(_ path: String) -> ConfigField? {
        if let field = flatFields[path] { return field }
        let parts = path.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let collection = collections[String(parts[0])] else { return nil }
        guard let child = collection.childId(inPathRemainder: String(parts[1])) else { return nil }
        return collection.fields(for: child).first { $0.path == path }
    }

    /// Sorted first segments of visible flat fields plus every collection base.
    var topics: [String] {
        var names = Set(flatFields.values.filter { $0.access != .hidden }.map(\.scope))
        names.formUnion(collections.keys)
        return names.sorted()
    }

    /// Visible fields under `topic`, plus the first child's fields as a sample
    /// when `topic` is a collection with children. Sorted by path.
    func fields(forTopic topic: String) -> [ConfigField] {
        var result = flatFields.values.filter {
            $0.access != .hidden && ($0.path == topic || $0.path.hasPrefix(topic + "."))
        }
        if let collection = collections[topic], let first = collection.childIds.first {
            result += collection.fields(for: first).filter { $0.access != .hidden }
        }
        return result.sorted { $0.path < $1.path }
    }
}
