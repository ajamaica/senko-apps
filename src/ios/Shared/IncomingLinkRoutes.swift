import Foundation

extension Notification.Name {
    static let openWebAppDeepLink = Notification.Name("openWebAppDeepLink")
}

@MainActor enum DeepLinkRouter {
    static func handle(url: URL, shareCoordinator: ShareCoordinator) {
        guard url.scheme == "senko", let host = url.host,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        func query(_ key: String) -> String? { components.queryItems?.first(where: { $0.name == key })?.value }
        let pending = DeepLinkCoordinator.shared
        switch host {
        case "artifacts":
            pending.pendingArtifact = SenkoArtifactStore.shared.items.first { SenkoArtifactStore.widgetID($0.id) == query("id") }
        case "action":
            switch url.path {
            case "/new_chat": SenkoWidgetAppBridge.handle(.newChat)
            // Only Senko's own widget link starts with the microphone on; another app's opens a plain chat.
            case "/voice_chat": SenkoWidgetAppBridge.handle(SenkoWidgetLinkKey.admits(query("key")) ? .voiceChat : .newChat)
            case "/task": if let id = query("id") { SenkoWidgetAppBridge.handle(.task(id)) }
            case "/prompt": if let text = query("text") { QuickActionRouter.shared.openPrompt(text) }
            default: break
            }
        case "group":
            // An invitation to a group chat: the join sheet shows who invited and asks before joining.
            if let code = PeopleChatInviteCode.find(in: url.absoluteString) { pending.pendingGroupInvite = code }
        case "share": shareCoordinator.raisePendingShare()
        case "views": if url.path == "/alarm" { pending.showAlarmList = true }
        case "open_terminal":
            // A command is shown for confirmation first, then only typed on the prompt,
            // cleaned to one short line (TerminalPrefill). Without one, the terminal opens.
            if let command = TerminalPrefill.clean(query("init_command")) {
                pending.offerTerminalCommand(command)
            } else {
                pending.showTerminal = true
            }
        case "session", "sessions":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !id.isEmpty { NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": id]) }
        case "settings": settings(path: components.path, query: query, pending: pending)
        case "open":
            guard let path = query("path"), !path.isEmpty else { return }
            openWeb(path: path, session: query("session"), title: components.fragment ?? "")
        default: break
        }
    }

    private static func settings(path: String, query: (String) -> String?, pending: DeepLinkCoordinator) {
        let parts = path.split(separator: "/").map(String.init)
        let argument = parts.count > 1 ? parts[1] : nil
        let target: SettingsDeepLinkTarget
        switch parts.first ?? "" {
        case "providers": target = argument.map { .providerDetail(instanceId: $0) } ?? .providers
        case "model-groups", "model_groups": target = argument.map { .modelGroupDetail(groupId: $0) } ?? .modelGroups
        case "mcp-servers", "mcp_servers", "mcp": target = argument.map { .mcpServerDetail(serverId: $0) } ?? .mcpIntegrations
        case "usage", "usage-stats", "usage_stats": target = .usage
        case "skills": target = .skills
        case "soul": target = .soul
        case "memory": target = .memory
        case "storage": target = .storage
        case "appearance": target = .appearance
        case "about": target = .about
        case "permissions": target = .permissions
        case "integrations": target = .integrations
        case "build-machines", "build_machines": target = CodeFeature.isEnabled ? .buildMachines : .home
        case "mount-external", "mount_external", "mounts", "mounted-folders", "mounted_folders": target = .mountedFolders
        case "shared-folders", "shared_folders": target = .sharedFolders
        case "logs":
            pending.pendingLogsTab = query("tab")
            target = .logs
        case "background":
            pending.setFocus(rawQueryValue: query("focus"))
            target = .background
        case "environments":
            if let key = query("create_key"), !key.isEmpty {
                pending.pendingEnvVarCreate = .init(key: key, value: query("create_value") ?? "", note: query("create_note") ?? "")
            }
            target = .environments
        case "rootfs", "rootfs-management", "rootfs_management", "mirrors":
            pending.pendingRootfsManagement = true
            return
        default: target = .home
        }
        pending.pendingSettingsTarget = target
    }

    private static func openWeb(path: String, session: String?, title: String) {
        let shortcut: WebAppShortcut
        if path.hasPrefix("attachments/"), let session, !session.isEmpty {
            shortcut = WebAppShortcut(htmlPath: String(path.dropFirst("attachments/".count)), pathScope: .sessionAttachment,
                scopeContext: session, title: title, iconRef: .preset("globe"), sourceSessionId: session)
        } else if path.hasPrefix("workspace/"), let session, !session.isEmpty {
            shortcut = WebAppShortcut(htmlPath: String(path.dropFirst("workspace/".count)), pathScope: .sessionWorkspace,
                scopeContext: session, title: title, iconRef: .preset("globe"), sourceSessionId: session)
        } else if path.hasPrefix("shared:") {
            shortcut = WebAppShortcut(htmlPath: String(path.dropFirst("shared:".count)), pathScope: .shared,
                scopeContext: nil, title: title, iconRef: .preset("globe"), sourceSessionId: nil)
        } else if path.hasPrefix("mount:") {
            let remainder = path.dropFirst("mount:".count)
            guard let separator = remainder.firstIndex(of: "/") else { return }
            shortcut = WebAppShortcut(htmlPath: String(remainder[remainder.index(after: separator)...]), pathScope: .mount,
                scopeContext: String(remainder[..<separator]), title: title, iconRef: .preset("globe"), sourceSessionId: nil)
        } else { return }
        NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            NotificationCenter.default.post(name: .openWebAppDeepLink, object: nil, userInfo: ["shortcut": shortcut])
        }
    }
}
