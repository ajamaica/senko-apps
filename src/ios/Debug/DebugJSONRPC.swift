#if DEBUG
import Foundation
import WebKit
import UIKit
import CloudKit
import AVFoundation
import SQLite3

final class DebugScreenshotBuffer: @unchecked Sendable {
    struct Entry {
        let id: Int
        let label: String
        let date: Date
        let pngData: Data

        var iso: String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.string(from: date)
        }
    }

    static let shared = DebugScreenshotBuffer()
    private let stateLock = NSLock()
    private var nextIdentifier = 1
    private var retainedIDs: [Int] = []
    private var images: [Int: Entry] = [:]

    init() {}

    @MainActor
    func capture(label: String = "", scale: Double = 0.5) throws -> Entry {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = scene.windows.first else {
            throw NSError(domain: "DebugScreenshotBuffer", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "No window"])
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = CGFloat(scale)
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let png = image.pngData() else {
            throw NSError(domain: "DebugScreenshotBuffer", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "PNG encode failed"])
        }
        return locked {
            let entry = Entry(id: nextIdentifier, label: label, date: Date(), pngData: png)
            nextIdentifier += 1
            images[entry.id] = entry
            retainedIDs.append(entry.id)
            if retainedIDs.count > 20 {
                images.removeValue(forKey: retainedIDs.removeFirst())
            }
            return entry
        }
    }

    func list() -> [Entry] { locked { retainedIDs.compactMap { images[$0] } } }
    func get(id: Int) -> Entry? { locked { images[id] } }
    func latest() -> Entry? { locked { retainedIDs.last.flatMap { images[$0] } } }
    func clear() -> Int {
        locked {
            let removed = retainedIDs.count
            retainedIDs.removeAll(keepingCapacity: true)
            images.removeAll(keepingCapacity: true)
            return removed
        }
    }
    private func locked<T>(_ operation: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return operation()
    }
}

final class DebugJSONRPC: @unchecked Sendable {
    private let viewInspector: DebugViewInspector
    init(inspector: DebugViewInspector) { viewInspector = inspector }

    func handle(json: String) async -> String {
        let metadata: [String: Any] = await MainActor.run {
            ["app": "SenkoApp",
             "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
             "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
             "device": DeviceIdentity.deviceName]
        }
        var response: [String: Any] = ["jsonrpc": "2.0", "id": NSNull(), "_meta": metadata]
        do {
            guard let data = json.data(using: .utf8),
                  let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DebugRPCErr(-32700, "Parse error")
            }
            response["id"] = request["id"] ?? NSNull()
            guard request["jsonrpc"] as? String == "2.0" else { throw DebugRPCErr(-32600, "Invalid Request: missing jsonrpc 2.0") }
            guard let method = request["method"] as? String else { throw DebugRPCErr(-32600, "Invalid Request: missing method") }
            let params = request["params"] as? [String: Any] ?? [:]
            // These press, type and scroll on screen. The publish sheet is the person's to answer.
            if ["debug.tap", "debug.inputText", "debug.scroll", "debug.scrollOffset"].contains(method),
               PublishConsentCoordinator.sheetIsPending {
                throw DebugRPCErr(-32000, "A confirmation sheet is waiting for the person. \(method) cannot run until they answer it.")
            }
            if method == "debug.tap" { response["result"] = try await tapRequest(params) }
            else { response["result"] = try await dispatch(method, params) }
        } catch let error as DebugRPCErr {
            response["error"] = ["code": error.code, "message": error.message]
        } catch {
            response["error"] = ["code": -32000, "message": error.localizedDescription]
        }
        guard JSONSerialization.isValidJSONObject(response), let data = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]),
              let output = String(data: data, encoding: .utf8) else { return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32000,"message":"Serialization failed"}}"# }
        return output
    }

    @MainActor private func dispatch(_ method: String, _ params: [String: Any]) async throws -> Any {
        switch method {
        case "rpc.discover": return DebugMethodRegistry.discover()
        case "provider.types": return DebugRPCProvider.types()
        case "provider.instances.list": return DebugRPCProvider.instancesList(includeDisabled: params["includeDisabled"] as? Bool ?? true)
        case "provider.instances.create": return try DebugRPCProvider.instancesCreate(params: params)
        case "provider.instances.update": return try DebugRPCProvider.instancesUpdate(params: params)
        case "provider.instances.delete": return try DebugRPCProvider.instancesDelete(params: params)
        case "provider.models.list": return try DebugRPCProvider.modelsList(params: params)
        case "provider.models.add": return try DebugRPCProvider.modelsAdd(params: params)
        case "provider.models.update": return try DebugRPCProvider.modelsUpdate(params: params)
        case "provider.models.delete": return try DebugRPCProvider.modelsDelete(params: params)
        case "provider.models.setModality": return try DebugRPCProvider.modelsSetModality(params: params)
        case "provider.models.setAgentLoop": return try DebugRPCProvider.modelsSetAgentLoop(params: params)
        case "provider.groups.list": return DebugRPCProvider.groupsList(params: params)
        case "provider.groups.create": return try DebugRPCProvider.groupsCreate(params: params)
        case "provider.groups.update": return try DebugRPCProvider.groupsUpdate(params: params)
        case "provider.groups.delete": return try DebugRPCProvider.groupsDelete(params: params)
        case "provider.groups.setDefault": return try DebugRPCProvider.groupsSetDefault(params: params)
        case "provider.groups.setAgentLoop": return try DebugRPCProvider.groupsSetAgentLoop(params: params)
        case "provider.models.refresh": return try await DebugRPCProvider.modelsRefresh(params: params)
        case "provider.export": return try DebugRPCProvider.exportInstance(params: params)
        case "provider.import": return try DebugRPCProvider.importInstance(params: params)
        case "provider.thinkingRules.list": return try await DebugRPCProvider.thinkingRulesList(params: params)
        case "provider.thinkingRules.add": return try await DebugRPCProvider.thinkingRulesAdd(params: params)
        case "provider.thinkingRules.delete": return try await DebugRPCProvider.thinkingRulesDelete(params: params)
        case "provider.thinkingRules.resolve": return try await DebugRPCProvider.thinkingRulesResolve(params: params)
        case "chat.debugRemoveMessages": return try await DebugRPCChat.debugRemoveMessages(params: params)
        case "chat.deleteFromMessage": return try await DebugRPCChat.deleteFromMessage(params: params)
        case "chat.models.list": return try DebugRPCChat.modelsList(params: params)
        case "chat.sessions.list": return await DebugRPCChat.sessionsList(params: params)
        case "chat.sessions.get": return try await DebugRPCChat.sessionsGet(params: params)
        case "chat.messages.list": return try await DebugRPCChat.messagesList(params: params)
        case "chat.prompt": return try await DebugRPCChat.prompt(params: params)
        case "chat.session.status": return try await DebugRPCChat.sessionStatus(params: params)
        case "chat.session.blocksDiff": return try await DebugRPCChat.blocksDiff(params: params)
        case "debug.measureCompare": return try await DebugRPCChat.measureCompare(params: params)
        case "chat.session.cancel": return try DebugRPCChat.sessionCancel(params: params)
        case "chat.thinking.setExpanded": return try DebugRPCChat.thinkingSetExpanded(params: params)
        case "chat.session.delete": return try await DebugRPCChat.sessionDelete(params: params)
        case "debug.folders.list": return try await DebugRPCChat.foldersList(params: params)
        case "debug.folders.create": return try await DebugRPCChat.foldersCreate(params: params)
        case "debug.folders.move": return try await DebugRPCChat.foldersMove(params: params)
        case "debug.folders.dissolve": return try await DebugRPCChat.foldersDissolve(params: params)
        case "debug.folders.get": return try await DebugRPCChat.foldersGet(params: params)
        case "debug.folders.rename": return try await DebugRPCChat.foldersRename(params: params)
        case "debug.sessions.badge": return try await DebugRPCChat.sessionsBadge(params: params)
        case "debug.appearance.set": return try await DebugRPCChat.appearanceSet(params: params)
        case "debug.sessions.pin": return try await DebugRPCChat.sessionsPin(params: params)
        case "debug.folders.pin": return try await DebugRPCChat.foldersPin(params: params)
        case "debug.folders.setAutoGrouping": return try await DebugRPCChat.foldersSetAutoGrouping(params: params)
        case "chat.compact.markers.list": return try await DebugRPCChat.compactMarkersList(params: params)
        case "chat.compact.before": return try await DebugRPCChat.compactBefore(params: params)
        case "chat.simulateLongMessage": return try await DebugRPCChat.simulateLongMessage(params: params)
        case "chat.compact.revert": return try await DebugRPCChat.compactRevert(params: params)
        case "config.get": return try await DebugRPCConfig.get(params: params)
        case "config.set": return try await DebugRPCConfig.set(params: params)
        case "config.topics": return try await DebugRPCConfig.topics(params: params)
        case "config.topicHelp": return try await DebugRPCConfig.topicHelp(params: params)
        case "config.audit": return try await DebugRPCConfig.audit(params: params)
        case "debug.mcp.list": return DebugRPCMCP.list()
        case "debug.mcp.import": return try DebugRPCMCP.importJSON(params: params)
        case "debug.mcp.delete": return try DebugRPCMCP.delete(params: params)
        case "debug.backup.export": return try await DebugRPCBackup.export(params: params)
        case "debug.backup.restore": return try await DebugRPCBackup.restore(params: params)
        case "debug.backup.inspect": return try await DebugRPCBackup.inspect(params: params)
        case "debug.backup.cleanup": return try await DebugRPCBackup.cleanup(params: params)
        case "debug.backup.open": return try await DebugRPCBackup.open(params: params)
        case "debug.backup.destinations": return try await DebugRPCBackup.destinations(params: params)
        case "debug.voiceCorrection.confusionList": return try await VoiceCorrectionDebugRPC.confusionList(params: params)
        case "debug.voiceCorrection.vocabularyList": return try await VoiceCorrectionDebugRPC.vocabularyList(params: params)
        case "debug.voiceCorrection.lookup": return try await VoiceCorrectionDebugRPC.lookup(params: params)
        case "debug.voiceCorrection.stats": return try await VoiceCorrectionDebugRPC.stats(params: params)
        case "debug.voiceCorrection.dryRunCorrection": return try await VoiceCorrectionDebugRPC.dryRunCorrection(params: params)
        case "debug.voiceCorrection.runCorrection": return try await VoiceCorrectionDebugRPC.runCorrection(params: params)
        case "debug.voiceCorrection.simulateVocabularyFilter": return try await VoiceCorrectionDebugRPC.simulateVocabularyFilter(params: params)
        case "debug.voiceCorrection.rebuildVocabulary": return try await VoiceCorrectionDebugRPC.rebuildVocabulary(params: params)
        case "debug.voiceCorrection.metrics": return try await VoiceCorrectionDebugRPC.metrics(params: params)
        case "debug.voiceCorrection.injectConfusionRecord": return try await VoiceCorrectionDebugRPC.injectConfusionRecord(params: params)
        case "debug.voiceCorrection.recordManualEdit": return try await VoiceCorrectionDebugRPC.recordManualEdit(params: params)
        case "debug.voiceCorrection.clearTable": return try await VoiceCorrectionDebugRPC.clearTable(params: params)
        case "debug.voiceCorrection.vocabularyStats": return try await VoiceCorrectionDebugRPC.vocabularyStats(params: params)
        case "debug.voiceCorrection.traceList": return try await VoiceCorrectionDebugRPC.traceList(params: params)
        case "debug.voiceCorrection.traceManualEdits": return try await VoiceCorrectionDebugRPC.traceManualEdits(params: params)
        case "debug.voiceCorrection.traceClear": return try await VoiceCorrectionDebugRPC.traceClear(params: params)
        case "debug.perfTrace.start": return DebugRPCPerfTrace.start(params: params)
        case "debug.perfTrace.stop": return DebugRPCPerfTrace.stop()
        case "debug.perfTrace.status": return DebugRPCPerfTrace.status()
        case "debug.perfTrace.flush": return DebugRPCPerfTrace.flush()
        case "debug.hangDetector.start": return DebugRPCHangDetector.start(params: params)
        case "debug.hangDetector.stop": return DebugRPCHangDetector.stop()
        case "debug.hangDetector.dump": return DebugRPCHangDetector.dump(params: params)
        case "debug.hangDetector.clear": return DebugRPCHangDetector.clear()
        case "debug.viewTree":
            let trees = viewInspector.buildTree(maxDepth: params["maxDepth"] as? Int ?? 50)
            return trees.count == 1 ? trees[0] as Any : trees
        case "debug.search": return viewInspector.search(keyword: try string(params, "keyword"), scope: params["scope"] as? String ?? "all")
        case "debug.inspect":
            let address = try string(params, "address")
            return viewInspector.inspect(address: address) ?? ["error": "View not found at address \(address)"]
        case "debug.highlight": return ["ok": viewInspector.highlight(address: try string(params, "address"), color: params["color"] as? String ?? "red", duration: params["duration"] as? Double ?? 2)]
        case "debug.agentTrace":
            if params["last"] as? Bool == true { return AgentRequestTrace.shared.getLast() ?? [:] }
            return ["traces": AgentRequestTrace.shared.getAll()]
        case "debug.agentTrace.clear":
            let clearRequests = params["llmRequests"] as? Bool ?? true
            var result: [String: Any] = ["clearedTraces": AgentRequestTrace.shared.clear(), "clearedLLMRequests": clearRequests]
            if clearRequests { result["clearedLLMRequestCount"] = LastAPIRequestBody.shared.getAll().count; LastAPIRequestBody.shared.clear() }
            return result
        case "debug.agentTrace.pause":
            if let paused = params["paused"] as? Bool {
                AgentRequestTrace.shared.setPaused(paused)
                if params["llmRequests"] as? Bool ?? true { LastAPIRequestBody.shared.setPaused(paused) }
            }
            return ["paused": AgentRequestTrace.shared.isPaused, "llmRequestsPaused": LastAPIRequestBody.shared.isPaused]
        case "debug.ls": return try listFiles(params)
        case "debug.readFile": return try readFile(params)
        case "debug.writeFile": return try writeFile(params)
        case "debug.shellExecute":
            let command = try string(params, "command")
            let duration = min(600, max(1, params["timeout"] as? Double ?? 60))
            let input = params["stdinScript"] as? Bool == true ? Data(command.utf8) : nil
            let arguments = input == nil ? ["/bin/sh", "-c", "cd /root || exit; " + command] : ["/bin/sh"]
            let environment = params["env"] as? [String: String] ?? [:]
            let sessionID = params["sessionId"] as? String
            let result = await Task.detached {
                ShellExecutor.executeSync(arguments: arguments, environment: environment, input: input, sessionID: sessionID, timeout: duration, lineCallback: nil)
            }.value
            return ["exitCode": result.exitCode, "pid": result.pid, "error": String(describing: result.error), "stdout": result.output, "stderr": result.errorOutput, "duration": result.duration, "timedOut": result.error == .timeout]
        case "debug.auth.list": return ["tokens": DebugAuthenticator.shared.listTokens(), "authRequired": DebugAuthenticator.shared.authRequired]
        case "debug.auth.revoke":
            guard let token = params["tok"] as? String else { throw DebugRPCErr(-32602, "Missing required param: tok") }
            return ["revoked": DebugAuthenticator.shared.revoke(tokId: token)]
        case "debug.auth.revokeAll": return ["revoked": DebugAuthenticator.shared.revokeAll()]
        case "debug.auth.setRequired":
            guard let required = params["required"] as? Bool else { throw DebugRPCErr(-32602, "Missing required param: required") }
            DebugAuthenticator.shared.setAuthRequired(required)
            return ["authRequired": required]
        case "debug.db.list", "debug.db.tables", "debug.db.schema", "debug.db.query": return try database(method, params)
        case "debug.browser.agentNav", "debug.browser.concurrentTest", "debug.browser.cancelTest", "debug.browser.setDeadTimeout", "debug.browser.listTabs", "debug.browser.pageInfo", "debug.browser.executeJS", "debug.browser.getReadable", "debug.browser.getText", "debug.browser.screenshot": return try await browser(method, params)
        case "debug.voiceInputs":
            var recordings = VoiceInputCapture.shared.getAll(includeAudio: params["includeAudio"] as? Bool ?? true)
            if let limit = params["last"] as? Int { recordings = Array(recordings.suffix(max(0, limit))) }
            return ["count": recordings.count, "voiceInputs": recordings]
        case "debug.llmRequests": return requestHistory(params)
        case "debug.logs.list", "debug.logs.read", "debug.logs.flush", "debug.logs.setEnabled": return try logs(method, params)
        case "debug.rootfs.reset":
            let keep = params["keepUserData"] as? Bool ?? true
            do {
                let backup = try await Task.detached { try RootfsManager.shared.reset(keepUserData: keep) }.value
                return ["reset": true, "keepUserData": keep, "relaunchRequired": false,
                        "backupPath": backup?.path as Any? ?? NSNull(),
                        "note": "Fresh Rust environment is active. The previous generation was preserved."]
            } catch { throw DebugRPCErr(-32000, "rootfs reset failed: \(error.localizedDescription)") }
        case "debug.screenshot", "debug.screenshot.capture", "debug.screenshot.list", "debug.screenshot.get", "debug.screenshot.clear": return try screenshots(method, params)
        case "debug.markdownSnapshot.setEnabled", "debug.markdownSnapshot.list", "debug.markdownSnapshot.get", "debug.markdownSnapshot.clear", "debug.messageListSnapshot.setEnabled", "debug.messageListSnapshot.list", "debug.messageListSnapshot.get", "debug.messageListSnapshot.clear", "debug.messageListSnapshot.captureNow": return try snapshots(method, params)
        case "debug.debugOverlay.setEnabled":
            guard let enabled = params["enabled"] as? Bool else { throw DebugRPCErr(-32602, "Missing required 'enabled' (bool).") }
            DebugViewOverlay.shared.setEnabled(enabled); return ["enabled": enabled]
        case "debug.debugOverlay.setMode": return try overlay(params)
        case "debug.envvar.list", "debug.envvar.set", "debug.envvar.delete": return environment(method, params)
        case "debug.sync.deviceId": return ["ok": true, "deviceId": DeviceIdentity.deviceId]
        case "debug.sync.allZones", "debug.sync.ckQuery", "debug.sync.zoneStats": return await cloud(method, params)
        case "debug.sync.transports":
            return ["isRunning": SyncCore.shared.isRunning, "transports": SyncCore.shared.transports.map { ["name": $0.name, "capabilities": $0.capabilities.rawValue, "isLan": $0.name.lowercased().contains("lan")] as [String: Any] }, "lanImplemented": false, "registeredRecordTypes": SyncableTypeRegistry.shared.allRecordTypes]
        case "debug.sync.tombstones":
            if let session = params["sessionId"] as? String, !session.isEmpty { return ["sessionId": session, "tombstoned": await TombstoneManager.shared.isTombstoned(sessionId: session)] }
            let ids = await TombstoneManager.shared.allTombstonedSessionIds(); return ["count": ids.count, "sessionIds": ids]
        case "debug.sync.dirtyByType": let summary = await SyncCore.shared.dirtySummary(); return ["total": summary.total, "byType": summary.byType]
        case "debug.tap": return try tap(params)
        case "debug.inputText": return try inputText(params)
        case "debug.scroll": return try scroll(params)
        case "debug.scrollOffset": return try scrollOffset(params)
        case "debug.openSession": return try await openSession(params)
        case "debug.providers.quickTest": return try await quickTest(params)
        case "debug.toolExec.getStatus": return CrashReporter.toolBreadcrumbStatus()
        case "debug.toolExec.setEnabled":
            guard let enabled = params["enabled"] as? Bool else { throw DebugRPCErr(-32602, "Invalid params: 'enabled' (bool) is required") }
            CrashReporter.toolBreadcrumbEnabled = enabled; return CrashReporter.toolBreadcrumbStatus()
        case "debug.sync.providerV3.setEnabled":
            let enabled = params["enabled"] as? Bool ?? true
            UserDefaults.standard.set(enabled, forKey: "cloudSync.providerV3.enabled"); return ["enabled": enabled]
        case "debug.sync.providerV3.status":
            let defaults = UserDefaults.standard, store = ProviderConfigStore.shared
            let counts = await store.db?.counts() ?? (instances: 0, entries: 0, groups: 0)
            return ["enabled": defaults.object(forKey: "cloudSync.providerV3.enabled") as? Bool ?? true,
                    "migrationCompleted": defaults.bool(forKey: "cloudSync.providerV3.migrationCompleted"),
                    "dbOpen": store.db != nil,
                    "counts": ["instances": counts.instances, "entries": counts.entries, "groups": counts.groups]]
        case "debug.scrollMetrics":
            if let enabled = params["enabled"] as? Bool { ScrollMetricsRecorder.shared.setEnabled(enabled); return ["enabled": enabled] }
            let events = ScrollMetricsRecorder.shared.snapshot(clear: params["clear"] as? Bool ?? false)
            return ["enabled": ScrollMetricsRecorder.shared.isEnabled, "count": events.count, "events": events]
        case "debug.voice.panel":
            guard let action = params["action"] as? String else { throw DebugRPCErr(-32602, "Invalid params: 'action' is required (open|close|mic)") }
            guard ["open", "close", "mic"].contains(action) else { throw DebugRPCErr(-32602, "Unknown action '\(action)' (open|close|mic)") }
            if action == "open" { VoiceModePreference.shared.isVoiceActive = true } else if action == "close" { VoiceModePreference.shared.isVoiceActive = false }
            else { NotificationCenter.default.post(name: Notification.Name("SenkoDebugVoiceMicTap"), object: nil) }
            return ["action": action, "voiceActive": VoiceModePreference.shared.isVoiceActive]
        case "debug.appInfo": return appInfo(params)
        default: throw DebugRPCErr(-32601, "Method not found: \(method). Call 'rpc.discover' to list available methods.")
        }
    }

    private func string(_ params: [String: Any], _ key: String, allowEmpty: Bool = false) throws -> String {
        guard let value = params[key] as? String, allowEmpty || !value.isEmpty else { throw DebugRPCErr(-32602, "Invalid params: '\(key)' is required") }
        return value
    }
    private func validatePath(_ path: String) throws {
        guard !path.split(separator: "/").contains("..") else { throw DebugRPCErr(-32602, "Invalid path: '..' components not allowed") }
    }
    private func hostURL(_ path: String) -> URL? {
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        for (name, base) in [("Documents", FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first),
                             ("Library", FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first),
                             ("AppGroup", FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app"))] {
            if relative == name || relative.hasPrefix(name + "/") {
                return relative == name ? base : base?.appendingPathComponent(String(relative.dropFirst(name.count + 1)))
            }
        }
        return nil
    }
    private func isGuestPath(_ path: String) -> Bool { hostURL(path) == nil }
    private func guestPath(_ path: String) -> String { path.hasPrefix("/") ? path : "/" + path }
    private func permissions(_ value: Any?) -> Int {
        if let number = value as? Int, number >= 0, number <= 0o7777 { return number }
        if let text = value as? String, let number = Int(text.hasPrefix("0o") ? String(text.dropFirst(2)) : text, radix: 8), number >= 0, number <= 0o7777 { return number }
        return 0o644
    }
    private func isoMilliseconds(_ date: Date) -> String { let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return formatter.string(from: date) }
    private func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    private func listFiles(_ params: [String: Any]) throws -> [[String: Any]] {
        let path = params["path"] as? String ?? "/"
        try validatePath(path)
        if isGuestPath(path) {
            let path = guestPath(path)
            return try SandboxKernel.shared.withFiles(sessionID: params["sessionId"] as? String, writing: false) { files in
                var remaining = 16384
                let maximumDepth = min(64, max(0, params["maxDepth"] as? Int ?? 3))
                func visit(_ path: String, depth: Int) throws -> [[String: Any]] {
                    var result: [[String: Any]] = []
                    for info in try files.list(path) {
                        guard remaining > 0 else { throw DebugRPCErr(-32000, "Listing exceeds limit") }; remaining -= 1
                        let name = (info.path as NSString).lastPathComponent
                        var row: [String: Any] = ["name": name, "type": info.isDirectory ? "directory" : (info.mode & 0o170000 == 0o120000 ? "symlink" : "file"), "size": info.size, "mode": info.mode, "modified": iso(Date(timeIntervalSince1970: TimeInterval(info.modified.first ?? 0)))]
                        if info.isDirectory && params["recursive"] as? Bool == true && depth < maximumDepth { row["children"] = try visit(info.path, depth: depth + 1) }
                        result.append(row)
                    }
                    return result
                }
                return try visit(path, depth: 0)
            }
        }
        let root = hostURL(path)!
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw DebugRPCErr(-32602, "Not a directory: \(path)") }
        func children(_ folder: URL, depth: Int) throws -> [[String: Any]] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { url in
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let directory = attributes[.type] as? FileAttributeType == .typeDirectory
                var row: [String: Any] = ["name": url.lastPathComponent, "type": directory ? "directory" : "file", "size": attributes[.size] ?? 0, "modified": iso(attributes[.modificationDate] as? Date ?? .distantPast)]
                if directory { row.removeValue(forKey: "size") }
                if directory && params["recursive"] as? Bool == true && depth < (params["maxDepth"] as? Int ?? 3) { row["children"] = try children(url, depth: depth + 1) }
                return row
            }
        }
        return try children(root, depth: 0)
    }
    private func readFile(_ params: [String: Any]) throws -> [String: Any] {
        let path = try string(params, "path")
        try validatePath(path)
        let url: URL
        if let host = hostURL(path) {
            guard FileManager.default.fileExists(atPath: host.path) else { throw DebugRPCErr(-32602, "File not found: \(path)") }
            url = host
        } else {
            url = try SandboxKernel.shared.cachedReadFile(guestPath(path), sessionID: params["sessionId"] as? String)
        }
        let offset = params["offset"] as? Int ?? 0, limit = params["limit"] as? Int
        guard offset >= 0, (limit ?? 0) >= 0 else { throw DebugRPCErr(-32602, "Offset and limit must be nonnegative") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        if params["offset"] as? Int == nil, params["limit"] as? Int == nil, size > 500 * 1024 * 1024 {
            throw DebugRPCErr(-32000, "File too large (\(size) bytes). Use offset/limit for partial reads.")
        }
        try handle.seek(toOffset: min(UInt64(offset), size))
        let requestedBytes = limit ?? Int(min(size, 500 * 1024 * 1024))
        let bytes = try handle.read(upToCount: requestedBytes) ?? Data()
        if params["base64"] as? Bool != true, let text = String(data: bytes, encoding: .utf8) { return ["size": size, "content": text, "encoding": "utf8"] }
        return ["size": size, "content": bytes.base64EncodedString(), "encoding": "base64"]
    }
    private func writeFile(_ params: [String: Any]) throws -> [String: Any] {
        let path = try string(params, "path"), content = try string(params, "content", allowEmpty: true), encoding = params["encoding"] as? String ?? "utf8"
        try validatePath(path)
        let bytes: Data
        switch encoding {
        case "utf8": bytes = Data(content.utf8)
        case "base64": guard let decoded = Data(base64Encoded: content) else { throw DebugRPCErr(-32602, "Invalid base64 content") }; bytes = decoded
        default: throw DebugRPCErr(-32602, "Invalid encoding: \(encoding). Use 'utf8' or 'base64'.")
        }
        if isGuestPath(path) {
            return try SandboxKernel.shared.withFiles(sessionID: params["sessionId"] as? String, writing: true) { files in
                let suppliedPath = path, path = guestPath(path)
                if params["overwrite"] as? Bool == false, (try? files.stat(path, follow: true)) != nil { throw DebugRPCErr(-32000, "File exists and overwrite=false: \(path)") }
                try files.mkdir((path as NSString).deletingLastPathComponent, parents: true)
                let destination = try files.path(path, writing: true)
                try bytes.write(to: destination)
                try FileManager.default.setAttributes([.posixPermissions: permissions(params["mode"])], ofItemAtPath: destination.path)
                return ["ok": true, "path": suppliedPath, "linuxPath": path, "size": bytes.count, "registeredInGuest": true]
            }
        }
        let url = hostURL(path)!
        if params["overwrite"] as? Bool == false && FileManager.default.fileExists(atPath: url.path) { throw DebugRPCErr(-32000, "File exists and overwrite=false: \(path)") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: permissions(params["mode"])], ofItemAtPath: url.path)
        return ["ok": true, "path": path, "hostPath": url.path, "size": bytes.count, "registeredInGuest": false]
    }
    private func database(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let names = ["senko", "skills", "provider-config", "voice-correction", "alarm-labels", "rootfs-meta"]
        let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("SenkoChat")
        func location(_ name: String) -> URL {
            if name == "senko" { return LegacyStorageMigration.chatDatabase(in: directory) }
            return name == "rootfs-meta" ? RootfsManager.shared.rootfsPath.appendingPathComponent("meta.db") : directory.appendingPathComponent(name + ".db")
        }
        if method == "debug.db.list" {
            return ["databases": names.map { name -> [String: Any] in
                let url = location(name), exists = FileManager.default.fileExists(atPath: url.path)
                var row: [String: Any] = ["name": name, "path": url.path, "exists": exists]
                if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) { row["sizeBytes"] = attributes[.size] }
                return row
            }]
        }
        guard let name = params["name"] as? String else { throw DebugRPCErr(-32602, method == "debug.db.tables" ? "Invalid params: 'name' is required (a db from debug.db.list)." : "Invalid params: 'name' is required.") }
        if method == "debug.db.query", params["sql"] as? String == nil { throw DebugRPCErr(-32602, "Invalid params: 'sql' is required.") }
        guard names.contains(name) else { throw DebugRPCErr(-32602, "Unknown db '\(name)'. Known: \(names.joined(separator: ", ")). Use debug.db.list.") }
        var connection: OpaquePointer?
        let openStatus = sqlite3_open_v2(location(name).path, &connection, SQLITE_OPEN_READONLY, nil)
        guard openStatus == SQLITE_OK, let connection else {
            let detail = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(openStatus)"
            if let connection { sqlite3_close(connection) }
            throw DebugRPCErr(-32000, "Failed to open db read-only: \(detail)")
        }
        defer { sqlite3_close(connection) }
        sqlite3_busy_timeout(connection, 5000)
        func query(_ sql: String, limit: Int = Int.max) throws -> (columns: [String], rows: [[String: Any]], truncated: Bool) {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw DebugRPCErr(-32000, "SQL error: \(String(cString: sqlite3_errmsg(connection)))") }
            defer { sqlite3_finalize(statement) }
            let columns = (0..<sqlite3_column_count(statement)).map { String(cString: sqlite3_column_name(statement, $0)) }
            var rows: [[String: Any]] = [], truncated = false
            while true {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { break }
                guard status == SQLITE_ROW else { throw DebugRPCErr(-32000, "SQL error: \(String(cString: sqlite3_errmsg(connection)))") }
                if rows.count >= limit { truncated = true; break }
                var row: [String: Any] = [:]
                for (index, column) in columns.enumerated() {
                    let i = Int32(index)
                    switch sqlite3_column_type(statement, i) {
                    case SQLITE_INTEGER: row[column] = sqlite3_column_int64(statement, i)
                    case SQLITE_FLOAT: row[column] = sqlite3_column_double(statement, i)
                    case SQLITE_TEXT: row[column] = String(cString: sqlite3_column_text(statement, i))
                    case SQLITE_BLOB: row[column] = ["__blob__": Int(sqlite3_column_bytes(statement, i))]
                    default: row[column] = NSNull()
                    }
                }
                rows.append(row)
            }
            return (columns, rows, truncated)
        }
        if method == "debug.db.tables" { return ["db": name, "tables": try query("SELECT name, type FROM sqlite_master WHERE type IN ('table','view') ORDER BY name").rows] }
        if method == "debug.db.schema" {
            if let table = params["table"] as? String {
                let escaped = table.replacingOccurrences(of: "'", with: "''")
                return ["db": name, "table": table, "columns": try query("PRAGMA table_info('\(escaped)')").rows, "indexes": try query("PRAGMA index_list('\(escaped)')").rows]
            }
            return ["db": name, "objects": try query("SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name").rows]
        }
        guard var sql = params["sql"] as? String else { throw DebugRPCErr(-32602, "Invalid params: 'sql' is required.") }
        sql = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        if sql.hasSuffix(";") { sql.removeLast() }
        if sql.contains(";") { throw DebugRPCErr(-32602, "Only a single statement is allowed (no ';' inside the query).") }
        let lower = sql.lowercased()
        guard ["select", "with", "pragma", "explain", "values"].contains(where: { lower.hasPrefix($0) }) else { throw DebugRPCErr(-32602, "Only read-only queries allowed (SELECT/WITH/PRAGMA/EXPLAIN/VALUES). Got: \(lower.prefix(20))…") }
        let result = try query(sql, limit: min(2000, max(1, params["limit"] as? Int ?? 200)))
        return ["db": name, "columns": result.columns, "rows": result.rows, "rowCount": result.rows.count, "truncated": result.truncated]
    }

    private func cloud(_ method: String, _ params: [String: Any]) async -> [String: Any] {
        let database = CKContainer(identifier: "iCloud.com.usesenko.app").privateCloudDatabase
        func failure(_ error: Error) -> [String: Any] {
            ["ok": false, "description": error.localizedDescription, "errorCode": (error as NSError).code,
             "ckCode": (error as? CKError)?.errorCode ?? -1]
        }
        if method == "debug.sync.allZones" {
            do {
                let zones = try await database.allRecordZones()
                return ["ok": true, "count": zones.count, "zones": zones.map { ["zoneName": $0.zoneID.zoneName, "ownerName": $0.zoneID.ownerName] }]
            } catch { return failure(error) }
        }
        if method == "debug.sync.ckQuery" {
            let type = params["recordType"] as? String ?? "MessageV2"
            let dateParser = ISO8601DateFormatter()
            let arguments: [Any] = (params["predicateArgs"] as? [String] ?? []).map { value in
                if let date = dateParser.date(from: value) { return date }
                return value
            }
            let predicate = (params["predicate"] as? String).map { format in
                arguments.isEmpty ? NSPredicate(format: format) : NSPredicate(format: format, argumentArray: arguments)
            } ?? NSPredicate(value: true)
            let query = CKQuery(recordType: type, predicate: predicate)
            if let key = params["sortKey"] as? String {
                query.sortDescriptors = [NSSortDescriptor(key: key, ascending: params["sortAscending"] as? Bool ?? false)]
            }
            let zone = CKRecordZone.ID(zoneName: params["zone"] as? String ?? "senko-shared", ownerName: CKCurrentUserDefaultName)
            do {
                let page = try await database.records(matching: query, inZoneWith: zone,
                    desiredKeys: params["desiredKeys"] as? [String], resultsLimit: params["limit"] as? Int ?? 5)
                let rows = page.matchResults.compactMap { _, outcome -> [String: Any]? in
                    guard case .success(let record) = outcome else { return nil }
                    return ["name": record.recordID.recordName, "type": record.recordType,
                            "fields": Dictionary(uniqueKeysWithValues: record.allKeys().map { ($0, String(describing: record[$0])) })]
                }
                return ["ok": true, "count": rows.count, "records": rows]
            } catch { return failure(error) }
        }
        let date = Date(timeIntervalSince1970: 946684800)
        let created = NSPredicate(format: "createdAt > %@", date as NSDate)
        let updated = NSPredicate(format: "updatedAt > %@", date as NSDate)
        let files = NSPredicate(format: "sessionId != %@", "__none__")
        typealias Query = (String, NSPredicate, String?)
        var zones: [(String, [Query])] = [
            ("senko-shared", [("SessionV2", created, nil), ("MessageV2", created, nil), ("CompactMarkerV2", created, nil), ("SessionFileV2", files, "asset_size"), ("SkillV2", updated, "assetSize")]),
            ("senko-devices", [("SyncDeviceV2", updated, nil)]),
            ("senko-secrets", [("ProviderConfigV2", updated, nil), ("EnvVarV2", updated, nil), ("EnvVarItem", updated, nil)]),
            (DeviceIdentity.zoneName, [("Session", created, nil), ("Message", created, nil), ("CompactMarker", created, nil), ("SessionFile", files, "fileSize")])]
        if let requestedZone = params["zone"] as? String {
            let defaults = zones.first { $0.0 == requestedZone }?.1 ?? []
            let queries: [Query]
            if let requestedTypes = params["recordTypes"] as? [String] {
                let known = zones.flatMap { $0.1 }
                queries = requestedTypes.map { type in
                    known.first { $0.0 == type } ?? (type, created, nil)
                }
            } else { queries = defaults }
            zones = [(requestedZone, queries)]
        }
        func formatted(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        var output: [[String: Any]] = [], totalCount = 0, totalBytes: Int64 = 0
        for (zoneName, queries) in zones {
            let zone = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
            var exists = true, count = 0, bytes: Int64 = 0, byType: [String: Any] = [:]
            for (type, predicate, assetKey) in queries {
                var typeCount = 0, typeBytes: Int64 = 0
                do {
                    let keys = assetKey.map { [$0] } ?? []
                    var page = try await database.records(matching: CKQuery(recordType: type, predicate: predicate), inZoneWith: zone, desiredKeys: keys, resultsLimit: CKQueryOperation.maximumResults)
                    while true {
                        typeCount += page.matchResults.count
                        if let assetKey {
                            for (_, outcome) in page.matchResults {
                                if case .success(let record) = outcome, let value = record[assetKey] as? NSNumber { typeBytes += value.int64Value }
                            }
                        }
                        guard let cursor = page.queryCursor else { break }
                        page = try await database.records(continuingMatchFrom: cursor, desiredKeys: keys, resultsLimit: CKQueryOperation.maximumResults)
                    }
                } catch {
                    if (error as? CKError)?.code == .zoneNotFound { exists = false; break }
                    typeCount = -1; typeBytes = -1
                }
                byType[type] = ["count": typeCount, "assetBytes": typeBytes, "assetSizeFormatted": formatted(typeBytes)]
                count += max(0, typeCount); bytes += max(0, typeBytes)
            }
            output.append(["zone": zoneName, "exists": exists, "recordCount": count, "assetBytes": bytes,
                           "assetSizeFormatted": formatted(bytes), "byType": byType])
            totalCount += count; totalBytes += bytes
        }
        return ["ok": true, "zones": output, "totalRecords": totalCount, "totalAssetBytes": totalBytes, "totalAssetSizeFormatted": formatted(totalBytes)]
    }

    @MainActor private func browser(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        if method == "debug.browser.setDeadTimeout" {
            let seconds = params["seconds"] as? Double
            BrowserTabPool.actionDeadTimeoutOverride = seconds
            return ["actionDeadTimeout": seconds ?? 300, "note": seconds == nil ? "reset to default 300s" : "override active"]
        }
        if ["debug.browser.agentNav", "debug.browser.concurrentTest"].contains(method) {
            guard let pool = BrowserTabPool.debugInstance else { throw DebugRPCErr(-32000, "No active browser session") }
            let url = params["url"] as? String ?? "about:blank"
            if method == "debug.browser.agentNav" {
                let result = try await pool.execute(action: BrowserActionInput(action: .navigate, url: url, selector: nil, text: nil, coordinateX: nil, coordinateY: nil, direction: nil, amount: nil, script: nil, userAgent: nil, maxDepth: nil, tabId: nil), singleTab: false)
                return ["success": result.success, "text": result.text, "tabId": result.tabId as Any? ?? NSNull()]
            }
            let count = min(4, max(2, params["count"] as? Int ?? 2))
            var rows = await withTaskGroup(of: [String: Any].self, returning: [[String: Any]].self) { group in
                for index in 0..<count {
                    group.addTask { @MainActor in
                        let start = Date()
                        let result = try? await pool.execute(action: BrowserActionInput(action: .navigate, url: url, selector: nil, text: nil, coordinateX: nil, coordinateY: nil, direction: nil, amount: nil, script: nil, userAgent: nil, maxDepth: nil, tabId: nil), singleTab: false)
                        return ["index": index, "success": result?.success ?? false, "tabId": result?.tabId as Any? ?? NSNull(), "durationMs": Int(Date().timeIntervalSince(start) * 1000)]
                    }
                }
                var values: [[String: Any]] = []
                for await row in group { values.append(row) }; return values
            }
            rows.sort { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
            let distinct = Set(rows.compactMap { $0["tabId"] as? Int }).count
            let verdict = distinct == count ? "OK: all \(count) actions got distinct tabs (fan-out worked)" : "RACE: \(count) concurrent navigates collapsed onto \(distinct) tab(s) — they serialized instead of running in parallel"
            return ["count": count, "url": url, "distinctTabs": distinct, "perAction": rows, "verdict": verdict]
        }
        if method == "debug.browser.cancelTest" {
            guard let pool = BrowserTabPool.debugInstance else { throw DebugRPCErr(-32000, "No active browser session") }
            return try await cancellationTest(params, pool: pool)
        }
        if method == "debug.browser.executeJS" { _ = try string(params, "script") }
        let pool = BrowserTabPool.debugInstance
        if method == "debug.browser.listTabs" {
            return ["tabs": (pool?.tabs ?? []).map { tab in ["id": tab.id, "url": tab.manager.currentURL, "title": tab.manager.pageTitle, "selected": tab.id == pool?.selectedTabId, "inUse": tab.inUse] as [String: Any] }]
        }
        guard let pool, !pool.tabs.isEmpty else { throw DebugRPCErr(-32000, "No tabs open") }
        let identifier = params["tabId"] as? Int ?? pool.selectedTabId
        guard let tab = pool.tab(identifier) else { throw DebugRPCErr(-32602, "Tab not found: \(identifier)") }
        let webView = tab.manager.webView
        func decoded(_ script: String) async throws -> Any {
            let value = try await webView.evaluateJavaScript(script) ?? NSNull()
            if let text = value as? String, let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) { return object }
            return value
        }
        switch method {
        case "debug.browser.executeJS":
            let result = try await webView.callAsyncJavaScript(try string(params, "script"), arguments: [:], in: nil, contentWorld: .page)
            return ["result": result]
        case "debug.browser.pageInfo":
            return ["tabId": tab.id, "url": webView.url?.absoluteString ?? "", "title": tab.manager.pageTitle,
                    "isLoading": tab.manager.isLoading, "canGoBack": webView.canGoBack, "canGoForward": webView.canGoForward,
                    "viewport": try await decoded("({scrollX:window.scrollX,scrollY:window.scrollY,pageWidth:document.documentElement.scrollWidth,pageHeight:document.documentElement.scrollHeight,viewportWidth:window.innerWidth,viewportHeight:window.innerHeight,readyState:document.readyState})")]
        case "debug.browser.screenshot":
            let image: UIImage = try await withCheckedThrowingContinuation { continuation in
                webView.takeSnapshot(with: nil) { image, error in
                    if let image { continuation.resume(returning: image) } else { continuation.resume(throwing: error ?? DebugRPCErr(-32000, "Screenshot failed")) }
                }
            }
            guard let data = image.pngData() else { throw DebugRPCErr(-32000, "Failed to encode screenshot") }
            return ["base64": data.base64EncodedString(), "size": data.count, "encoding": "png"]
        case "debug.browser.getReadable": return try await decoded(BrowserUseJS.getReadable()) as? [String: Any] ?? [:]
        default: return try await decoded(BrowserUseJS.getText(selector: params["selector"] as? String)) as? [String: Any] ?? [:]
        }
    }
    @MainActor private func cancellationTest(_ params: [String: Any], pool: BrowserTabPool) async throws -> [String: Any] {
        let urlText = try string(params, "url")
        guard !pool.tabs.isEmpty else { throw DebugRPCErr(-32000, "No tabs open") }
        let id = params["tabId"] as? Int ?? pool.selectedTabId
        guard let tab = pool.tab(id) else { throw DebugRPCErr(-32602, "Tab not found: \(id)") }
        guard let url = URL(string: urlText) else { throw DebugRPCErr(-32602, "Invalid URL") }
        let webView = tab.manager.webView
        webView.load(URLRequest(url: url))
        func check(_ candidate: WKWebView) async -> [String: Any] {
            let start = Date()
            return await withCheckedContinuation { continuation in
                let gate = ResponseGate(continuation)
                candidate.evaluateJavaScript("1+1") { value, error in
                    gate.finish(["responsive": error == nil, "value": error.map { "err:" + $0.localizedDescription } ?? String(describing: value ?? NSNull()), "ms": Int(Date().timeIntervalSince(start) * 1000)])
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                    gate.finish(["responsive": false, "value": "TIMEOUT", "ms": Int(Date().timeIntervalSince(start) * 1000)])
                }
            }
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let before = await check(webView)
        var method = params["method"] as? String ?? "stopLoading"
        switch method {
        case "stopLoading": webView.stopLoading()
        case "reload": webView.reload()
        case "loadBlank": webView.load(URLRequest(url: URL(string: "about:blank")!))
        case "closeReopen":
            _ = pool.closeTab(id: id)
            method = "closeReopen (tab dropped)"
        case "none": break
        default: method = "unknown:" + method
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        var candidate = webView
        var identity = ""
        if params["method"] as? String == "closeReopen" {
            _ = pool.newTab(url: "about:blank", forAgent: false)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let fresh = pool.tab(pool.selectedTabId)?.manager.webView { candidate = fresh }
            identity = candidate === webView ? " (WARNING: same WKWebView object as pinned!)" : " (distinct new WKWebView)"
        }
        var after = await check(candidate); after["identity"] = identity
        let verdict: String
        if before["responsive"] as? Bool == true { verdict = "page did NOT pin (test invalid — before eval succeeded)" }
        else if after["responsive"] as? Bool == true { verdict = "RECOVERED: \(method) unblocked the WebView" }
        else { verdict = "STILL STUCK: \(method) did NOT recover the WebView" }
        return ["url": urlText, "method": method, "beforeCancel": before, "afterCancel": after, "verdict": verdict]
    }

    @MainActor private func screenshots(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let buffer = DebugScreenshotBuffer.shared
        func info(_ entry: DebugScreenshotBuffer.Entry, image: Bool = false) -> [String: Any] {
            var result: [String: Any] = ["id": entry.id, "label": entry.label, "timestamp": entry.iso, "size": entry.pngData.count]
            if image { result["base64"] = entry.pngData.base64EncodedString(); result["encoding"] = "png" }; return result
        }
        switch method {
        case "debug.screenshot.capture": return info(try buffer.capture(label: params["label"] as? String ?? "", scale: params["scale"] as? Double ?? 0.5))
        case "debug.screenshot.list": let entries = buffer.list(); return ["count": entries.count, "entries": entries.map { info($0) }]
        case "debug.screenshot.clear": return ["cleared": buffer.clear()]
        case "debug.screenshot.get":
            if let id = params["id"] as? Int {
                guard let entry = buffer.get(id: id) else { throw DebugRPCErr(-32602, "Screenshot not found: \(id)") }; return info(entry, image: true)
            }
            guard let entry = buffer.latest() else { throw DebugRPCErr(-32000, "No screenshots captured") }; return info(entry, image: true)
        default:
            let windows = appWindows(), index = params["window"] as? Int ?? 0
            guard windows.indices.contains(index) else { throw DebugRPCErr(-32602, "Invalid window index: \(index)") }
            let window = windows[index], format = UIGraphicsImageRendererFormat()
            format.scale = params["scale"] as? Double ?? 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
            guard let bytes = image.pngData() else { throw DebugRPCErr(-32000, "Failed to encode screenshot") }
            return ["base64": bytes.base64EncodedString(), "size": bytes.count, "encoding": "png"]
        }
    }
    @MainActor private func snapshots(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let markdown = method.hasPrefix("debug.markdownSnapshot.")
        if method.hasSuffix(".setEnabled") {
            guard let enabled = params["enabled"] as? Bool else { throw DebugRPCErr(-32602, "Missing required 'enabled' (bool).") }
            if markdown { MarkdownSnapshotCollector.isEnabled = enabled } else { MessageListSnapshotCollector.isEnabled = enabled }
            return ["enabled": enabled]
        }
        if method.hasSuffix(".clear") {
            if markdown { MarkdownSnapshotCollector.shared.clear() } else { MessageListSnapshotCollector.shared.clear() }; return ["cleared": true]
        }
        if method.hasSuffix(".list") {
            let rows = markdown ? MarkdownSnapshotCollector.shared.listBrief() : MessageListSnapshotCollector.shared.listBrief(); return ["count": rows.count, "snapshots": rows]
        }
        if method.hasSuffix(".captureNow") {
            if let collection = allViews().compactMap({ $0 as? NoAnimationCollectionView }).first { MessageListSnapshotCollector.captureManually(collectionView: collection) }; return ["ok": true]
        }
        guard let id = params["id"] as? String else { throw DebugRPCErr(-32602, "Missing required 'id' (string).") }
        guard let row = markdown ? MarkdownSnapshotCollector.shared.getFull(id: id) : MessageListSnapshotCollector.shared.getFull(id: id) else { throw DebugRPCErr(-32004, "Snapshot '\(id)' not found (may have been evicted from ring buffer).") }; return row
    }
    @MainActor private func overlay(_ params: [String: Any]) throws -> [String: Any] {
        guard let mode = params["mode"] as? String else { throw DebugRPCErr(-32602, "Missing required 'mode' (string: 'all'|'byType'|'byTypePrefix'|'byAddress').") }
        switch mode {
        case "all": DebugViewOverlay.shared.setMode(.all)
        case "byType":
            guard let type = params["type"] as? String else { throw DebugRPCErr(-32602, "'byType' requires 'type' (string class name).") }; DebugViewOverlay.shared.setMode(.byType(type))
        case "byTypePrefix":
            guard let type = params["type"] as? String else { throw DebugRPCErr(-32602, "'byTypePrefix' requires 'type' (string class-name prefix).") }; DebugViewOverlay.shared.setMode(.byTypePrefix(type))
        case "byAddress":
            guard let address = params["address"] as? String else { throw DebugRPCErr(-32602, "'byAddress' requires 'address' (string '0x...').") }; DebugViewOverlay.shared.setMode(.byAddress(address))
        default: throw DebugRPCErr(-32602, "Unknown mode '\(mode)'. Expected 'all'|'byType'|'byTypePrefix'|'byAddress'.")
        }
        return ["mode": mode]
    }
    @MainActor private func environment(_ method: String, _ params: [String: Any]) -> [String: Any] {
        let store = EnvVarStore.shared
        var params = params
        if let key = params["key"] as? String { params["key"] = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        func row(_ entry: EnvVarEntry) -> [String: Any] {
            var row: [String: Any] = ["id": entry.id, "key": entry.key, "note": entry.note, "createdAt": iso(entry.createdAt), "updatedAt": iso(entry.createdAt), "hasValue": !(store.value(forKey: entry.key) ?? "").isEmpty]
            if params["includeValues"] as? Bool == true { row["value"] = store.value(forKey: entry.key) ?? "" }; return row
        }
        if method.hasSuffix(".list") { let rows = store.entries.map(row); return ["count": rows.count, "entries": rows] }
        let entry = (params["id"] as? String).flatMap { store.entry(id: $0) } ?? (params["key"] as? String).flatMap { key in store.entries.first { $0.key == key } }
        if method.hasSuffix(".delete") {
            guard params["id"] != nil || params["key"] != nil else { return ["deleted": false, "error": "missing id or key"] }
            guard let entry else { return ["deleted": false] }; store.delete(id: entry.id); return ["deleted": true, "id": entry.id, "key": entry.key]
        }
        if let entry {
            store.update(id: entry.id, key: params["key"] as? String ?? entry.key, value: params["value"] as? String ?? store.value(forKey: entry.key) ?? "", note: params["note"] as? String)
            return row(store.entry(id: entry.id) ?? entry)
        }
        guard let key = params["key"] as? String else { return ["error": "missing key"] }
        store.add(key: key, value: params["value"] as? String ?? "", note: params["note"] as? String ?? "")
        guard let created = store.entries.first(where: { $0.key == key }) else { return ["error": "add failed (invalid key or duplicate)"] }; return row(created)
    }
    private func logs(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let logger = LoggingManager.shared
        if method.hasSuffix(".setEnabled") {
            guard let enabled = params["enabled"] as? Bool else { throw DebugRPCErr(-32602, "Invalid params: 'enabled' (bool) is required") }
            logger.isEnabled = enabled; return ["enabled": enabled]
        }
        if method.hasSuffix(".list") {
            return ["enabled": logger.isEnabled, "logDirectory": logger.logDirectory.path, "totalSize": logger.totalLogSize(), "files": logger.logFiles().map { ["name": $0.name, "size": $0.size, "modified": iso($0.date), "type": $0.type] }]
        }
        if method.hasSuffix(".flush") {
            logger.flushSync()
            var result: [String: Any] = ["ok": true, "enabled": logger.isEnabled, "name": NSNull(), "size": NSNull(), "modified": NSNull()]
            if let file = logger.logFiles().first { result["name"] = file.name; result["size"] = file.size; result["modified"] = iso(file.date) }; return result
        }
        let name = try string(params, "name")
        guard !name.contains("/"), !name.contains("\\"), name != ".." else { throw DebugRPCErr(-32602, "Invalid params: 'name' must be a filename, not a path") }
        guard FileManager.default.fileExists(atPath: logger.logDirectory.appendingPathComponent(name).path) else { throw DebugRPCErr(-32602, "Log file not found: \(name)") }
        let handle = try FileHandle(forReadingFrom: logger.logDirectory.appendingPathComponent(name))
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let offset = max(0, params["offset"] as? Int ?? 0)
        let limit = min(1048576, max(0, params["limit"] as? Int ?? 524288))
        try handle.seek(toOffset: min(UInt64(offset), size))
        let slice = try handle.read(upToCount: limit) ?? Data()
        let count = slice.count
        var result: [String: Any] = ["name": name, "size": size, "offset": offset, "bytesRead": count,
                                     "content": String(data: slice, encoding: .utf8) ?? slice.base64EncodedString()]
        if UInt64(offset) + UInt64(count) < size { result["truncated"] = true; result["nextOffset"] = offset + count }
        return result
    }
    @MainActor private func appWindows() -> [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }
    @MainActor private func allViews() -> [UIView] {
        func descend(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descend) }
        return appWindows().flatMap(descend)
    }
    private func tapRequest(_ params: [String: Any]) async throws -> [String: Any] {
        let strategy: String
        if let identifier = params["identifier"] as? String { strategy = "identifier=\(identifier)" }
        else if let label = params["label"] as? String { strategy = "label=\(label)" }
        else if let text = params["text"] as? String { strategy = "text=\(text) partial=\(params["partial"] as? Bool ?? true)" }
        else { return try await tap(params) }
        let result = await Self.withMainActorTimeout(strategy: strategy, seconds: 3) {
            do { return try self.tap(params) }
            catch let error as DebugRPCErr { return ["_wireError": error.code, "_wireMessage": error.message] }
            catch { return ["_wireError": -32000, "_wireMessage": error.localizedDescription] }
        }
        if let code = result["_wireError"] as? Int { throw DebugRPCErr(code, result["_wireMessage"] as? String ?? "") }
        if result["_coordinateFallback"] as? Bool == true {
            if let forwarded = await Self.forwardTapToICTRL(params: params) { return forwarded }
            return await MainActor.run {
                var local = result; local.removeValue(forKey: "_coordinateFallback")
                if let point = local["point"] as? [String: CGFloat], let x = point["x"], let y = point["y"] {
                    _ = self.activatePoint(CGPoint(x: x, y: y), strategy: strategy)
                }
                return local
            }
        }
        return result
    }
    @MainActor private func tap(_ params: [String: Any]) throws -> [String: Any] {
        let target: DebugViewInspector.TapTarget?
        let strategy: String
        if let identifier = params["identifier"] as? String {
            target = viewInspector.findTarget(identifier: identifier); strategy = "identifier=\(identifier)"
        } else if let label = params["label"] as? String {
            target = viewInspector.findTarget(text: label, partial: false, preferHittable: true); strategy = "label=\(label)"
        } else if let text = params["text"] as? String {
            let partial = params["partial"] as? Bool ?? true
            target = viewInspector.findTarget(text: text, partial: partial, preferHittable: true); strategy = "text=\(text) partial=\(partial)"
        } else if let x = params["x"] as? Double, let y = params["y"] as? Double {
            if let address = params["address"] as? String, !address.isEmpty {
                guard let view = viewInspector.findView(byAddress: address) else { return ["ok": false, "error": "View not found at address \(address)"] }
                AutoTouch.simulateTap(at: CGPoint(x: x, y: y), in: view)
                return ["ok": true, "via": "coordinate", "view": address, "point": ["x": x, "y": y]]
            }
            var result = activatePoint(CGPoint(x: x, y: y), strategy: "coordinate"); result.removeValue(forKey: "strategy"); return result
        } else { throw DebugRPCErr(-32602, "Invalid params: pass 'identifier', 'label', 'text' (with optional 'partial'), or numeric 'x' + 'y'") }
        guard let target else { return ["ok": false, "error": "no on-screen element matched", "strategy": strategy] }
        let action = viewInspector.resolveActionable(target)
        var via = action.description
        var needsCoordinateFallback = false
        var exception: NSString?
        let completed = SenkoCatchObjCException({
            switch action {
            case .control(let control): control.sendActions(for: .touchUpInside)
            case .collectionCell(let collection, let index, let cell):
                func activate(_ view: UIView) -> Bool {
                    if view.accessibilityActivate() { return true }
                    return view.subviews.contains(where: activate)
                }
                if activate(cell) { via += "→accessibilityActivate" }
                else if collection.delegate?.collectionView?(collection, shouldSelectItemAt: index) ?? true {
                    collection.selectItem(at: index, animated: false, scrollPosition: [])
                    collection.delegate?.collectionView?(collection, didSelectItemAt: index)
                    via += "→didSelect"
                } else {
                    needsCoordinateFallback = true
                    via += "→coordinate(\(Int(target.screenPoint.x)),\(Int(target.screenPoint.y)))"
                }
            case .tableCell(let table, let index): table.delegate?.tableView?(table, didSelectRowAt: index)
            case .buttonElement(let element):
                if !element.accessibilityActivate() { needsCoordinateFallback = true; via = "buttonElement→coordinate" }
            case .activatableView(let view):
                if !view.accessibilityActivate() { needsCoordinateFallback = true; via = "activatableView→coordinate" }
            case .coordinate: needsCoordinateFallback = true; via = "coordinate"
            }
        }, &exception)
        guard completed else { return ["ok": false, "strategy": strategy, "error": "target action raised NSException: \(exception as String? ?? "unknown")"] }
        var result: [String: Any] = ["ok": true, "strategy": strategy, "via": via, "point": ["x": target.screenPoint.x, "y": target.screenPoint.y]]
        if needsCoordinateFallback { result["_coordinateFallback"] = true }
        return result
    }

    @MainActor private func activatePoint(_ point: CGPoint, strategy: String) -> [String: Any] {
        AutoTouch.simulateTap(at: point, in: appWindows().first(where: { $0.isKeyWindow }))
        return ["ok": true, "strategy": strategy, "via": "coordinate", "point": ["x": point.x, "y": point.y]]
    }
    @MainActor private func inputText(_ params: [String: Any]) throws -> [String: Any] {
        guard let text = params["text"] as? String, !text.isEmpty else { throw DebugRPCErr(-32602, "Invalid params: 'text' (string) is required") }
        return ["ok": AutoTouch.inputText(text), "length": text.count]
    }
    @MainActor private func scroll(_ params: [String: Any]) throws -> [String: Any] {
        guard let x = params["x"] as? Double, let y = params["y"] as? Double else { throw DebugRPCErr(-32602, "Invalid params: 'x' and 'y' (start point) are required") }
        let deltaX = params["deltaX"] as? Double ?? 0, deltaY = params["deltaY"] as? Double ?? 0
        AutoTouch.simulateScroll(at: CGPoint(x: x, y: y), deltaX: deltaX, deltaY: deltaY, in: appWindows().first(where: { $0.isKeyWindow }))
        return ["ok": true, "start": ["x": x, "y": y], "delta": ["x": deltaX, "y": deltaY]]
    }
    @MainActor private func scrollOffset(_ params: [String: Any]) throws -> [String: Any] {
        guard let collection = allViews().reversed().compactMap({ $0 as? UIScrollView }).first(where: { $0.contentSize.height > $0.bounds.height }) else { throw DebugRPCErr(-32000, "No scrollable collection view found") }
        if let offset = params["y"] as? Double {
            if let coordinator = collection.delegate as? CollectionViewMessageListV3.Coordinator { coordinator.scrollMode = .userBrowsing }
            let low = -collection.adjustedContentInset.top
            let high = max(low, collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom)
            collection.setContentOffset(CGPoint(x: collection.contentOffset.x, y: min(high, max(low, offset))), animated: params["animated"] as? Bool ?? false)
        }
        return ["offsetY": collection.contentOffset.y, "contentHeight": collection.contentSize.height, "boundsHeight": collection.bounds.height, "insetTop": collection.adjustedContentInset.top, "insetBottom": collection.adjustedContentInset.bottom]
    }
    @MainActor private func openSession(_ params: [String: Any]) async throws -> [String: Any] {
        let session = try string(params, "sessionId")
        guard await ChatStore.shared.getSession(session) != nil else { throw DebugRPCErr(-32602, "Session not found: \(session)") }
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": session])
        return ["ok": true, "sessionId": session]
    }
    @MainActor private func quickTest(_ params: [String: Any]) async throws -> [String: Any] {
        guard let id = params["entryId"] as? String else { throw DebugRPCErr(-32602, "Missing required 'entryId' (string).") }
        guard let entry = ProviderConfigStore.shared.entry(for: id) else { throw DebugRPCErr(-32602, "No model entry found for id '\(id)'.") }
        let kinds: [ModelProbeKind]
        if let requested = params["kinds"] as? [String] { kinds = requested.compactMap(ModelProbeKind.init(rawValue:)) }
        else {
            let modality = entry.model.capabilities.supportedModalities
            kinds = ModelProbeKind.allCases.filter { kind in
                switch kind {
                case .text: return modality.contains(.textOutput)
                case .imageGen: return modality.contains(.imageOutput)
                case .speechOut: return modality.contains(.audioOutput)
                case .transcription: return modality.contains(.audioInput)
                }
            }
        }
        guard !kinds.isEmpty else { throw DebugRPCErr(-32602, "No applicable test kinds for model '\(entry.model.displayName)'.") }
        var results: [[String: Any]] = []
        for kind in kinds {
            let started = Date()
            let status: String, detail: String
            do {
                switch try await TestSession.performTestStatic(kind, entry: entry) {
                case .running: status = "running"; detail = ""
                case .failure(let message): status = "error"; detail = message
                case .text(let value): status = "ok"; detail = value
                case .image(let bytes): status = "ok"; detail = "\(bytes.count) bytes"
                case .audio(let bytes):
                    status = "ok"
                    let duration = (try? AVAudioPlayer(data: bytes).duration) ?? -1
                    detail = "\(bytes.count) bytes, \(String(format: "%.2fs", duration.isFinite ? duration : -1))"
                case .transcript(let spoken, let heard): status = "ok"; detail = "spoken: \(spoken) | heard: \(heard)"
                }
            } catch { status = "error"; detail = error.localizedDescription }
            results.append(["kind": kind.rawValue, "status": status, "elapsed": String(format: "%.2fs", Date().timeIntervalSince(started)), "detail": detail])
        }
        return ["model": entry.model.displayName, "modelId": entry.model.id, "entryId": entry.id, "results": results]
    }
    private func requestHistory(_ params: [String: Any]) -> [String: Any] {
        var entries = LastAPIRequestBody.shared.getAll()
        if let last = params["last"] as? Int { entries = Array(entries.suffix(max(0, last))) }
        if params["formatted"] as? Bool == true { return ["count": entries.count, "text": entries.enumerated().map { $0.element.formatted(index: $0.offset + 1) }.joined(separator: "\n\n")] }
        let rows: [[String: Any]] = entries.map { entry in
            var row: [String: Any] = ["provider": entry.provider, "timestamp": isoMilliseconds(entry.timestamp), "requestBody": entry.requestBody]
            row["requestHeaders"] = entry.redactedRequestHeaders; row["requestURL"] = entry.redactedRequestURL; row["requestMethod"] = entry.requestMethod
            if let usage = entry.usage { row["usage"] = ["inputTokens": usage.inputTokens, "outputTokens": usage.outputTokens, "cacheCreationTokens": usage.cacheCreationTokens, "cacheReadTokens": usage.cacheReadTokens] }
            row["responseHeaders"] = entry.redactedResponseHeaders; row["responseStatusCode"] = entry.responseStatusCode; row["responseBody"] = entry.responseBody; row["durationMs"] = entry.durationMs; row["tag"] = entry.tag
            return row
        }
        return ["count": rows.count, "requests": rows]
    }
    private func appInfo(_ params: [String: Any]) -> [String: Any] {
        let bundle = Bundle.main
        let executable = bundle.executableURL ?? bundle.bundleURL
        let attributes = try? FileManager.default.attributesOfItem(atPath: executable.path)
        var result: [String: Any] = ["buildDate": iso(attributes?[.modificationDate] as? Date ?? Date()),
                "bundlePath": bundle.bundlePath,
                "dataPath": RootfsManager.shared.storagePath.path,
                "documentsPath": FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path,
                "libraryPath": FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].path,
                "rootfsPath": FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("alpine-rootfs").path,
                "shellLeakGuard": ShellExecutor.leakGuardStatus()]
        if params["includeDiskUsage"] as? Bool == true {
            func diskSize(_ root: URL) -> Int64 {
                guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
                var total: Int64 = 0
                for case let file as URL in files {
                    if let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true { total += Int64(info.fileSize ?? 0) }
                }
                return total
            }
            result["diskUsage"] = ["bundle": diskSize(bundle.bundleURL),
                                   "documents": diskSize(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]),
                                   "rootfsData": diskSize(RootfsManager.shared.storagePath)]
        }
        return result
    }

    static func forwardTapToICTRL(params: [String: Any]) async -> [String: Any]? {
        let element: String, strategy: String, match: String
        if let identifier = params["identifier"] as? String { element = identifier; strategy = "identifier=\(identifier)"; match = "exact" }
        else if let label = params["label"] as? String { element = label; strategy = "label=\(label)"; match = "exact" }
        else if let text = params["text"] as? String {
            let partial = params["partial"] as? Bool ?? true
            element = text; strategy = "text=\(text) partial=\(partial)"; match = partial ? "contains" : "exact"
        } else { return nil }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8200/rpc")!)
        request.httpMethod = "POST"; request.timeoutInterval = 3
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "find_and_tap",
            "params": ["bundle_id": Bundle.main.bundleIdentifier ?? "com.usesenko.app", "element_id": element, "match": match]])
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = envelope["error"] as? [String: Any] {
            return ["ok": false, "via": "ictrl", "strategy": strategy, "ictrl_status": 200,
                    "error": "ictrl: " + (error["message"] as? String ?? String(describing: error))]
        }
        guard var result = envelope["result"] as? [String: Any] else { return nil }
        result["ok"] = true; result["strategy"] = strategy; result["via"] = "ictrl"
        return result
    }
    private final class ResponseGate: @unchecked Sendable {
        let lock = NSLock()
        var continuation: CheckedContinuation<[String: Any], Never>?
        init(_ continuation: CheckedContinuation<[String: Any], Never>) { self.continuation = continuation }
        func finish(_ value: [String: Any]) { lock.lock(); let pending = continuation; continuation = nil; lock.unlock(); pending?.resume(returning: value) }
    }
    static func withMainActorTimeout(strategy: String, seconds: Double, _ body: @escaping @MainActor () -> [String: Any]) async -> [String: Any] {
        await withCheckedContinuation { continuation in
            let gate = ResponseGate(continuation)
            Task { @MainActor in gate.finish(body()) }
            DispatchQueue.global().asyncAfter(deadline: .now() + max(0, seconds)) { gate.finish(["ok": false, "strategy": strategy, "error": "main thread busy — request timed out after \(seconds)s; try 'identifier' if you know one, or fall back to x/y", "timedOutAfter": seconds]) }
        }
    }
}
#endif
