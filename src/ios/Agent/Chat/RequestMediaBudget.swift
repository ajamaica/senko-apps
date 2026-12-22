import Foundation

extension AIChatViewModel {
    nonisolated static var senkoPersistentBase: URL { SenkoPaths.sessionsRoot }
    nonisolated static var senkoLinuxBaseDir: String { SenkoPaths.Guest.base }
    nonisolated static var senkoAttachmentsLinuxDir: String { SenkoPaths.Guest.attachments }
    nonisolated static var senkoOffloadsLinuxDir: String { SenkoPaths.Guest.offloads }
    nonisolated static var senkoWorkspaceLinuxDir: String { SenkoPaths.Guest.workspace }
    nonisolated static var senkoBrowserLinuxDir: String { SenkoPaths.Guest.browser }
    nonisolated static var senkoMemoryLinuxDir: String { SenkoPaths.Guest.memory }
    nonisolated static var senkoSkillsLinuxDir: String { SenkoPaths.Guest.skills }
    nonisolated static var senkoSharedLinuxDir: String { SenkoPaths.Guest.shared }
    nonisolated static var senkoMcpServersLinuxDir: String { SenkoPaths.Guest.mcpServers }
    nonisolated static var senkoMountsLinuxDir: String { SenkoPaths.Guest.mounts }
    nonisolated static var senkoAppGroupRoot: URL { SenkoPaths.filesRoot }
    nonisolated static var senkoConfigRoot: URL { SenkoPaths.configRoot }
    nonisolated static var senkoMemoryPersistentDir: URL { SenkoPaths.memory }
    nonisolated static var senkoSkillsPersistentDir: URL { SenkoPaths.skills }
    nonisolated static var senkoSharedPersistentDir: URL { SenkoPaths.shared }
    nonisolated static var senkoMcpServersPersistentDir: URL { SenkoPaths.mcpServers }
    nonisolated static func senkoOffloadsPersistentDir(for session: String) -> URL { SenkoPaths.session(session, "offloads") }
    nonisolated static func senkoAttachmentsPersistentDir(for session: String) -> URL { SenkoPaths.session(session, "attachments") }
    nonisolated static func senkoWorkspacePersistentDir(for session: String) -> URL { SenkoPaths.session(session, "workspace") }
    nonisolated static func senkoBrowserPersistentDir(for session: String) -> URL { SenkoPaths.session(session, "browser") }
    nonisolated static func senkoUploadsDir(for session: String) -> URL {
        senkoAttachmentsPersistentDir(for: session).appendingPathComponent("uploads", isDirectory: true)
    }

    struct OffloadResult {
        let linuxPath: String
        let saved: Bool
    }

    func offloadToolOutput(_ text: String, toolName: String, toolId: String) -> OffloadResult {
        let name = toolName.replacingOccurrences(of: "/", with: "_") + "_\(Int(Date().timeIntervalSince1970))_" + toolId.prefix(8) + ".txt"
        let folder = Self.senkoOffloadsPersistentDir(for: sessionId ?? "unknown")
        let path = Self.senkoOffloadsLinuxDir + "/" + name
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appendingPathComponent(name), options: .atomic)
        } catch {
            AppLogger(category: "RequestMediaBudget").error("Tool output archive failed: \(error.localizedDescription)")
            return OffloadResult(linuxPath: path, saved: false)
        }
        return OffloadResult(linuxPath: path, saved: true)
    }

    func applyRequestImageBudget(_ history: [AgentMessage]) -> [AgentMessage] {
        let folder = Self.senkoAttachmentsPersistentDir(for: sessionId ?? "unknown").appendingPathComponent("spillover", isDirectory: true)
        let managed = resolveCurrentEntry()?.providerInstanceId == SenkoManaged.instanceID
        guard let budget = RequestImageBudget.apply(to: history, limit: managed ? SenkoBootstrap.requestImageBytes : Self.kRequestImageMaxBytes, perImage: Self.kPerImageMaxBytes, spill: { image in
            let name = RequestImageBudget.spillFileName(image.data, mimeType: image.mimeType)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let destination = folder.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: destination.path) {
                    try image.data.write(to: destination, options: .atomic)
                }
                return Self.senkoAttachmentsLinuxDir + "/spillover/" + name
            } catch { return nil }
        }) else { return history }
        // The notice names the 25 MB limit; Senko's own model has another, and its older pictures stay readable by path.
        if !managed { transientNotice = String(format: AppLocalized("Older %lld image(s) elided from request to fit 25MB budget"), Int64(budget.dropped)) }
        return budget.history
    }

    static func elidedImagePlaceholder(linuxPath: String?) -> String {
        RequestImageBudget.placeholder(path: linuxPath)
    }

    nonisolated static func friendlyErrorMessage(_ raw: String) -> String {
        ProviderErrorHint.message(for: raw)
    }

    nonisolated static func jpegEncode(_ data: Data, maxLongEdge: CGFloat, quality: CGFloat) -> Data? {
        ImageReencoder.jpeg(data, maxEdge: maxLongEdge, quality: quality)
    }
}
