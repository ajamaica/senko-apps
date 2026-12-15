import Foundation

/// A build machine the person added in Settings › Build machines: their computer or a server Code reaches over SSH with
/// this device's key (`CodeDeviceKey`; there is no password, and nothing here is a secret). Kept in Code's app data
/// (`BuildMachineStore`), never in a project or anywhere a Code shell can read or write. Every field is the person's
/// text: shown through `CodeVisibleText`, never trusted as markup. The rules are the engine's (`Machine::check`,
/// code/engine/src/remote/mod.rs), checked here first so the editor can say which field to fix.
/// Android twin: code/run/BuildMachine.kt.
struct BuildMachine: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var host: String
    var port: Int = 22
    var user: String
    var workFolder: String

    static let defaultPort = 22
    /// Where mirrors go unless the person picks another folder: `<workFolder>/<project>`.
    static let defaultWorkFolder = "~/senko-builds"

    static let maxNameBytes = 128
    static let maxHostBytes = 253
    static let maxUserBytes = 64
    static let maxWorkFolderBytes = 1024

    init(id: UUID = UUID(), name: String = "", host: String = "", port: Int = BuildMachine.defaultPort, user: String = "",
         workFolder: String = BuildMachine.defaultWorkFolder) {
        self.id = id; self.name = name; self.host = host; self.port = port; self.user = user; self.workFolder = workFolder
    }

    /// `user@host:port`, an IPv6 address in brackets.
    var address: String {
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        let shown = bare.contains(":") ? "[\(bare)]" : bare
        return "\(user)@\(shown):\(port)"
    }

    /// The machine as the engine takes it (`{"id","name","host","port","user","workFolder"}`, the id in lowercase).
    var engineForm: EngineForm {
        EngineForm(id: id.uuidString.lowercased(), name: name, host: host, port: port, user: user, workFolder: workFolder)
    }

    struct EngineForm: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let host: String
        let port: Int
        let user: String
        let workFolder: String
    }

    /// The host as the engine pins and compares it: lowercase, no final dot, an IPv6 address without brackets; nil for
    /// a host the rules refuse.
    static func normalizedHost(_ host: String) -> String? {
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        if let ip = ipAddress(bare) { return ip }
        guard bare.count == host.count else { return nil }
        var name = host
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, name.utf8.count <= maxHostBytes else { return nil }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        let ok = labels.allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.utf8.allSatisfy { $0.isASCIIAlphanumeric || $0 == UInt8(ascii: "-") }
        }
        return ok ? name.lowercased() : nil
    }

    /// An IP address literal in its canonical form (`inet_ntop`), else nil.
    private static func ipAddress(_ text: String) -> String? {
        var v4 = in_addr(), v6 = in6_addr()
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if inet_pton(AF_INET, text, &v4) == 1, inet_ntop(AF_INET, &v4, &buffer, socklen_t(buffer.count)) != nil {
            return String(cString: buffer)
        }
        if inet_pton(AF_INET6, text, &v6) == 1, inet_ntop(AF_INET6, &v6, &buffer, socklen_t(buffer.count)) != nil {
            return String(cString: buffer)
        }
        return nil
    }
}

/// What makes a machine unusable, one per field.
enum BuildMachineIssue: String, CaseIterable, Equatable, Hashable, Sendable {
    case emptyName
    /// Over 128 bytes, or a control character.
    case badName
    /// Not a host name or an IP address: `user@host`, `host:22`, spaces and options are refused.
    case badHost
    /// Not 1 to 65535.
    case badPort
    case emptyUser
    /// Not 1 to 64 of `A-Z a-z 0-9 . _ -`, or starting with `-`.
    case badUser
    /// Not absolute (`/…`) or in the home folder (`~/…`); `/`, `~`, `~/` and `$HOME` themselves, a `..` part, a control
    /// character or over 1024 bytes. Mirrors replace what is in `<workFolder>/<project>`, so the home folder or the
    /// whole disk can never be one.
    case workFolderUnsafe

    /// Every issue of `machine`, in field order; empty when it is usable.
    static func of(_ machine: BuildMachine) -> [BuildMachineIssue] {
        var issues: [BuildMachineIssue] = []
        let name = machine.name
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.emptyName) }
        else if name.utf8.count > BuildMachine.maxNameBytes || name.unicodeScalars.contains(where: isControl) { issues.append(.badName) }
        if BuildMachine.normalizedHost(machine.host) == nil { issues.append(.badHost) }
        if !(1...65535).contains(machine.port) { issues.append(.badPort) }
        if machine.user.isEmpty { issues.append(.emptyUser) }
        else if !userOK(machine.user) { issues.append(.badUser) }
        if !workFolderOK(machine.workFolder) { issues.append(.workFolderUnsafe) }
        return issues
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }

    private static func userOK(_ user: String) -> Bool {
        user.utf8.count <= BuildMachine.maxUserBytes && !user.hasPrefix("-")
            && user.utf8.allSatisfy { $0.isASCIIAlphanumeric || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-") }
    }

    private static func workFolderOK(_ folder: String) -> Bool {
        guard !folder.isEmpty, folder.utf8.count <= BuildMachine.maxWorkFolderBytes,
              !folder.unicodeScalars.contains(where: isControl) else { return false }
        let rest: Substring
        if folder.hasPrefix("~/") { rest = folder.dropFirst(2) }
        else if folder.hasPrefix("/") { rest = folder.dropFirst() }
        else { return false }
        let parts = rest.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
        return !parts.isEmpty && !parts.contains("..")
    }
}

private extension UInt8 {
    var isASCIIAlphanumeric: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self)
    }
}
