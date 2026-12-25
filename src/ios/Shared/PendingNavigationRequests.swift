import Foundation
import Combine

enum SettingsDeepLinkTarget: Equatable {
    case home, providers, providerDetail(instanceId: String), modelGroups, modelGroupDetail(groupId: String)
    case usage, skills, soul, memory, storage, mountedFolders, sharedFolders, logs, appearance, background
    case about, permissions, environments, mcpIntegrations, mcpServerDetail(serverId: String), buildMachines, integrations
    case automations
}

@MainActor final class DeepLinkCoordinator: ObservableObject {
    static let shared = DeepLinkCoordinator()
    struct EnvVarCreate {
        var key: String
        var value: String
        var note: String = ""
    }
    @Published var pendingArtifact: SenkoArtifact?
    @Published var pendingSettingsTarget: SettingsDeepLinkTarget?
    @Published var pendingEnvVarCreate: EnvVarCreate?
    @Published var pendingRootfsManagement = false
    @Published var pendingLogsTab: String?
    @Published var pendingSessionId: String?
    @Published var pendingSearchQuery: String?
    /// The code of a group chat invitation link that was opened.
    @Published var pendingGroupInvite: String?
    @Published var pendingFocus: [String: Bool?] = [:]
    @Published var showAlarmList = false
    @Published var showTerminal = false
    @Published var terminalInitCommand: String?
    /// A command a link asks to type in a terminal, waiting for the user to see
    /// it and confirm (`TerminalCommandConfirmation`). Nothing opens before that.
    @Published var pendingTerminalCommand: String?

    /// A link's command waits for confirmation. While one is waiting, a new one
    /// is dropped, never swapped in under the dialog.
    func offerTerminalCommand(_ command: String) {
        guard pendingTerminalCommand == nil else { return }
        pendingTerminalCommand = command
    }

    /// The user confirmed the command the dialog showed: only that text opens the
    /// terminal, typed, not run.
    func confirmTerminalCommand(shown: String) {
        guard pendingTerminalCommand == shown else { return }
        confirmTerminalCommand()
    }

    private func confirmTerminalCommand() {
        guard let command = pendingTerminalCommand else { return }
        pendingTerminalCommand = nil
        terminalInitCommand = command
        showTerminal = true
    }

    func cancelTerminalCommand() { pendingTerminalCommand = nil }
    @Published var pendingOfficeDocument: URL?
    @Published var pendingOfficeImport: OfficeOpenWith.Request?
    @Published var pendingImageProject: URL?
    /// A Code project folder to open (an agent's or card's open): Code's library shows and opens it. Only while
    /// `CodeFeature` is on (`requestCodeProject`).
    @Published var pendingCodeProject: URL?
    /// A video project a document chat asked for (VideosEditorDocuments): Videos shows, and its screen opens the project.
    @Published var pendingVideoProject: UUID?
    /// A video another app shared with "Open in Senko": Videos shows, and its screen makes a project from it.
    @Published var pendingVideoMedia: URL?
    @Published var showEnvironmentVariables = false
    @Published var showPermissions = false

    enum Presentation: Hashable { case document, imageProject, videoProject, codeProject }
    private var origins: [Presentation: String] = [:]
    private var claimed: Set<Presentation> = []
    private var publishing: Set<Presentation> = []

    func requestDocument(_ url: URL, from sessionId: String? = nil) {
        prepare(.document, origin: sessionId)
        pendingOfficeDocument = url
        publishing.remove(.document)
    }

    func requestImageProject(_ url: URL, from sessionId: String? = nil) {
        prepare(.imageProject, origin: sessionId)
        pendingImageProject = url
        publishing.remove(.imageProject)
    }

    /// Ignored while `CodeFeature` is off: nothing presents it then.
    func requestCodeProject(_ url: URL, from sessionId: String? = nil) {
        guard CodeFeature.isEnabled else { return }
        prepare(.codeProject, origin: sessionId)
        pendingCodeProject = url
        publishing.remove(.codeProject)
    }

    func requestVideoProject(_ id: UUID, from sessionId: String? = nil) {
        prepare(.videoProject, origin: sessionId)
        pendingVideoProject = id
        publishing.remove(.videoProject)
    }

    private func prepare(_ kind: Presentation, origin: String?) {
        origins[kind] = origin
        claimed.remove(kind)
        publishing.insert(kind)
    }

    func claim(_ kind: Presentation, for window: SenkoWindowContext?) -> Bool {
        let pending: Bool = switch kind {
        case .document: pendingOfficeDocument != nil
        case .imageProject: pendingImageProject != nil
        case .videoProject: pendingVideoProject != nil
        case .codeProject: pendingCodeProject != nil
        }
        guard pending || publishing.contains(kind), !claimed.contains(kind),
              window?.isTarget(origin: origins[kind]) ?? true else { return false }
        claimed.insert(kind)
        return true
    }

    func setFocus(rawQueryValue: String?) {
        var values: [String: Bool?] = [:]
        for token in (rawQueryValue ?? "").split(separator: ",") {
            let pair = token.split(separator: ":", maxSplits: 1)
            guard let first = pair.first else { continue }
            let key = first.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            let value = pair.count == 2 ? pair[1].trimmingCharacters(in: .whitespaces).lowercased() : ""
            let expected: Bool?
            switch value {
            case "true", "1": expected = true
            case "false", "0": expected = false
            default: expected = nil
            }
            values.updateValue(expected, forKey: key)
        }
        pendingFocus = values
    }

    func consumeFocus() -> [String: Bool?] {
        defer { pendingFocus = [:] }
        return pendingFocus
    }

    static func shouldFocus(_ key: String, current: Bool, in directives: [String: Bool?]) -> Bool {
        guard let expected = directives[key] else { return false }
        return expected.map { $0 != current } ?? true
    }
}
