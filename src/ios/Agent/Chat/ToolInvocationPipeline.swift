import Foundation
import UIKit

private let invocationLogger = AppLogger(category: "AIChatVM")

extension AIChatViewModel {
    static let maxConcurrentTools = 10
    var runningCommandPids: Set<Int32> {
        get { runningCommandPid == 0 ? [] : [runningCommandPid] }
        set { runningCommandPid = newValue.first ?? 0 }
    }

    actor BatchImageBudget {
        private var available: Int
        private(set) var strippedCount = 0
        var strippedSoFar: Int { strippedCount }
        init(initial: Int) { available = max(0, initial) }
        func reserveSlot() -> Bool {
            guard available > 0 else { strippedCount += 1; return false }
            available -= 1
            return true
        }
    }

    struct ToolExecOutcome {
        let toolId: String
        let toolName: String
        let resultPart: AgentContentPart
        let snapshotEntry: (toolName: String, snapshot: ToolSnapshot)?
        let snapshotItem: ToolSnapshotItem?
        let cancelled: Bool
    }

    private struct InvocationResult {
        var text = ""
        var success = false
        var cancelled = false
        var image: Data?
        var mime: String?
        var page: String?
        var imagePath: String?
    }

    private static let invocationCancelled = "<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>"

    func executeSingleToolUse(tu: StreamResult.ToolEntry, msgIdx: Int,
                              tools: [AgentToolDefinition], batchBudget: BatchImageBudget) async -> ToolExecOutcome {
        // Intent receipts are Senko's durable at-most-once boundary.
        guard let run = intentRun else {
            return await performInvocation(tu, messageIndex: msgIdx, catalogue: tools, budget: batchBudget)
        }
        do {
            let (key, receipt) = try run.beginTool(id: tu.id, name: tu.name, args: tu.args)
            if let receipt, let output = receipt.output {
                return receiptOutcome(tu, messageIndex: msgIdx, output: output, success: receipt.succeeded == true)
            }
            let result = await performInvocation(tu, messageIndex: msgIdx, catalogue: tools, budget: batchBudget)
            if case .toolResult(_, _, let output, let isError, _, _, _, _) = result.resultPart {
                try run.completeTool(key: key, output: output, succeeded: !isError, cancelled: result.cancelled)
            }
            return result
        } catch {
            return receiptOutcome(tu, messageIndex: msgIdx, output: error.localizedDescription, success: false)
        }
    }

    private func invocationBlock(_ messageIndex: Int, _ blockIndex: Int) -> AssistantBlock? {
        guard messages.indices.contains(messageIndex), messages[messageIndex].blocks.indices.contains(blockIndex) else { return nil }
        return messages[messageIndex].blocks[blockIndex]
    }

    private func receiptOutcome(_ call: StreamResult.ToolEntry, messageIndex: Int, output: String, success: Bool) -> ToolExecOutcome {
        if let block = invocationBlock(messageIndex, call.blockIdx) {
            block.content = output
            block.toolStatus = success ? .success : .failed(message: output)
        }
        return ToolExecOutcome(toolId: call.id, toolName: call.name,
            resultPart: .toolResult(id: call.id, name: call.name, content: output, isError: !success),
            snapshotEntry: nil, snapshotItem: nil, cancelled: Task.isCancelled)
    }

    private func invocationOutcome(_ call: StreamResult.ToolEntry, result: InvocationResult, snapshot: ToolSnapshot) async -> ToolExecOutcome {
        let resolver = await ChatStore.shared.mediaFileURLResolver()
        return ToolExecOutcome(toolId: call.id, toolName: call.name,
            resultPart: .toolResult(id: call.id, name: call.name, content: result.text, isError: !result.success,
                imageData: result.image, imageMimeType: result.mime, pageURL: result.page, imageLinuxPath: result.imagePath),
            snapshotEntry: (call.name, snapshot),
            snapshotItem: ToolSnapshotItem(id: call.id, toolName: call.name, snapshot: snapshot, mediaResolver: resolver),
            cancelled: result.cancelled)
    }

    private func performInvocation(_ call: StreamResult.ToolEntry, messageIndex: Int,
                                   catalogue: [AgentToolDefinition], budget: BatchImageBudget) async -> ToolExecOutcome {
        func block() -> AssistantBlock? { invocationBlock(messageIndex, call.blockIdx) }
        func refuse(_ output: String, display: String, status: ToolBlockStatus, cancelled: Bool = false) async -> ToolExecOutcome {
            block()?.content = display
            block()?.toolStatus = status
            if !cancelled { toolLoopDetector.record(toolName: call.name, params: call.args, result: nil, errorMessage: output, toolCallId: call.id) }
            return await invocationOutcome(call, result: InvocationResult(text: output, cancelled: cancelled),
                snapshot: ToolSnapshot(type: .text, text: output, mediaRef: nil, duration: nil))
        }
        if Task.isCancelled || userDidCancel {
            return await refuse(Self.invocationCancelled, display: Self.invocationCancelled, status: .cancelled, cancelled: true)
        }
        let check = toolLoopDetector.check(toolName: call.name, params: call.args)
        if check.level == .critical, let message = check.message {
            return await refuse(message, display: message, status: .failed(message: "loop blocked"))
        }
        let needsRepair = catalogue.first(where: { $0.name == call.name })?.required.contains { field in
            guard let value = call.args[field], !(value is NSNull) else { return true }
            if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return !(value is [Any]) && !(value is [String: Any])
        } ?? false
        let repaired = needsRepair
            ? Self.repairToolArgs(name: call.name, args: call.args, rawTail: call.inputChunkRing.last, tools: catalogue)
            : ToolArgsRepairOutcome(args: call.args, repairs: [])
        let arguments = repaired.args
        let truncation = repaired.repairs.first { $0.hasPrefix("truncation+") }
        if let truncation, ["file_write", "file_edit"].contains(call.name) {
            let target = ((arguments["path"] as? String) ?? (arguments["file_path"] as? String)).map { " to " + $0 } ?? ""
            let output = "Error: This call was NOT executed. Its argument stream was truncated in transit (repair strategy: \(truncation)), so the `content` your client sent was cut short and would have written an incomplete file\(target). Nothing was written to disk — the target file is unchanged.\n\nThe most likely cause is the response hitting its output-token limit mid-argument. Re-issue this write in smaller pieces: write the first part, then append the rest with follow-up calls, rather than repeating the same oversized call."
            let display = AppLocalized("Blocked: arguments were truncated in transit")
            return await refuse(output, display: display, status: .failed(message: display))
        }
        if let rejection = Self.preflightValidateToolCall(name: call.name, args: arguments, tools: catalogue) {
            let output = "Error: Tool call rejected before execution. \(rejection) The arguments your client sent were empty or missing required fields — re-issue the call with all required parameters filled in. Do not retry with the same empty arguments."
            let display = AppLocalized("Blocked invalid tool call")
            return await refuse(output, display: display, status: .failed(message: display))
        }
        if let toolApproval, !(await toolApproval(call.name, arguments)) {
            let output = "Error: The user did not allow this action, so it was not run. Do not try it again; answer without it, or say what you could not do." // l10n-ok: said to the model
            let display = AppLocalized("Not allowed")
            return await refuse(output, display: display, status: .failed(message: display))
        }
        let serialized = JSONSerialization.isValidJSONObject(arguments)
            ? (try? JSONSerialization.data(withJSONObject: arguments)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}" : "{}"
        var result = InvocationResult()
        /// A call the attached editor runs: its tools, and the built-in file tools it replaces.
        func runOnEditor() async {
            let response = await EditorToolCall.$id.withValue(call.id) {
                await runEditorTool(name: call.name, argumentsJSON: serialized)
            }
            // What an editor returns is not an app note, the same as file_read output.
            result.text = PromptTags.neutralizeReminders(response.text)
            result.success = response.success
            if response.imagePNG != nil, !activeModelHasNativeVision {
                result.text += "\n" + EditorHostToolResult.unseenNote
            } else {
                result.image = response.imagePNG
                result.mime = response.imagePNG == nil ? nil : response.imageMIME
            }
            block()?.content = result.text
        }
        // A Code conversation runs only its allowlist, decided by its stored kind and failing closed.
        let codeConversation = await isCodeConversation()
        do {
            switch call.name {
            case let name where codeConversation && !codeConversationAllows(name, offering: false):
                result.text = ["file_read", "file_write", "file_edit"].contains(name) && editorHost == nil
                    ? Self.noFileToolsText : Self.codeToolUnavailableText(name)
                block()?.content = result.text
            case let name where replacedBuiltIn(name):
                // The host's own file tools (Code: through its engine), never the chat's file path.
                await runOnEditor()
            case "shell_execute":
                result = try await runInvocationShell(serialized, call: call, block: block)
            case "file_read", "file_write", "file_edit":
                do {
                    let response: FileToolResult
                    switch call.name {
                    case "file_read": response = try await executeFileRead(from: serialized)
                    case "file_write": response = try await executeFileWrite(from: serialized)
                    default: response = try await executeFileEdit(from: serialized)
                    }
                    // What a file says is not an app note.
                    result.text = call.name == "file_read" ? PromptTags.neutralizeReminders(response.output) : response.output
                    result.success = response.success
                } catch { result.text = "Error: " + error.localizedDescription }
                block()?.content = result.text
                if result.success, let path = arguments["path"] as? String {
                    let normalized = GuestPaths.normalize(path)
                    if call.name == "file_read", let id = SkillStore.shared.skillIdFromPath(normalized) { SkillStore.shared.recordSkillUse(id) }
                    if call.name != "file_read", normalized.contains("/skills/"), normalized.hasSuffix("SKILL.md") { SkillStore.shared.reload() }
                }
            case "memory_write", "memory_get":
                let response = call.name == "memory_write" ? executeMemoryWrite(from: serialized) : executeMemoryGet(from: serialized)
                result.text = PromptTags.neutralizeReminders(response.output); result.success = response.success
                block()?.content = result.text
            case "browser_use": result = try await runInvocationBrowser(serialized, block: block)
            case "read_image": result = await runInvocationImage(arguments, id: call.id, block: block)
            default:
                if editorToolNames.contains(call.name) {
                    await runOnEditor()
                } else {
                    result.text = "Error: Unknown tool '\(call.name)'"
                }
            }
        } catch is CancellationError {
            let previous = block()?.content ?? ""
            result.text = previous.isEmpty ? Self.invocationCancelled : previous + "\n" + Self.invocationCancelled
            result.cancelled = true
        } catch {
            result.text = "Error: " + error.localizedDescription
            block()?.content = result.text
        }
        if !result.cancelled, Task.isCancelled, userDidCancel {
            result.text += "\n" + Self.invocationCancelled
            result.cancelled = true
            block()?.content = result.text
        }
        let duration = block()?.toolStartTime.map { Date().timeIntervalSince($0) }
        let snapshot = await invocationSnapshot(name: call.name, args: arguments, output: result.text,
            imagePath: result.imagePath, duration: duration, block: block)
        if let current = block() {
            current.toolDuration = duration
            if result.cancelled { current.toolStatus = .cancelled }
            else if result.success, truncation != nil { current.toolStatus = .failed(message: AppLocalized("Arguments truncated in transit — result may be incomplete")) }
            else { current.toolStatus = result.success ? .success : .failed(message: result.text.components(separatedBy: "\n").first ?? "Failed") }
            scrollToBottomSignal.send()
        }
        invocationLogger.info("[ToolLifecycle] Completed toolId=\(call.id) tool=\(call.name) success=\(result.success) cancelled=\(result.cancelled) appState=\(UIApplication.shared.applicationState == .active ? "fg" : "bg")")
        if result.text.isEmpty { result.text = "(no output)" }
        // An on-device model gets a short form of a long JSON result; a result
        // that carries a card is never cut, or the card could not be drawn.
        // Whatever is left out, the file saved beside it holds the output as
        // the tool gave it, never the short form.
        // A Code conversation's tool results carry no host-read sequence either (no card field Senko would draw, no
        // terminal control record). Not the project's file tools: the model reads a file as it is, or an edit copying a
        // read line would write the rewrite into the file.
        if conversationOwnsShell, !replacedBuiltIn(call.name), call.name != "file_search" {
            result.text = CodePlainOutput.plain(result.text)
        }
        let complete = result.text
        var carriesCard = false
        var shortened = false
        if let entry = resolveCurrentEntry(), AppleAI.runsOnDevice(entry.model.id) {
            // Two rows of each list are enough for a window under 12K (Apple's is 8K).
            let digest = LocalModelRuntime.digest(result.text, keeping: effectiveContextWindow(for: entry.model) < 12_000 ? 2 : 4)
            result.text = digest.text
            shortened = digest.dropped
            carriesCard = !LocalModelRuntime.cards(in: result.text).isEmpty
        }
        let limit = toolResultCharacterLimit
        let cut = result.text.count > limit && !carriesCard
        // A result with a card needs no pointer to the rest: the card shows the
        // user every row, and a small model told where the full report is reads
        // it at once, which filled an 8K window and compacted the chat.
        if cut || (shortened && !carriesCard) {
            let saved = offloadToolOutput(complete, toolName: call.name, toolId: call.id)
            if saved.saved, cut {
                if ["shell_execute", "browser_use"].contains(call.name) {
                    result.text = String(result.text.prefix(limit / 2)) + "\n\n...\n\n" + result.text.suffix(limit / 2)
                } else { result.text = String(result.text.prefix(limit)) }
                result.text += "\n\n[OUTPUT TRUNCATED] Full output (\(complete.count) chars) saved to: \(saved.linuxPath)"
                if let url = linuxPathToSenkoURL(saved.linuxPath) { result.text += "\nsenko_url: " + url }
                result.text += "\nUse file_read tool to read the complete output."
            } else if saved.saved {
                result.text += "\n[Lists shortened. The complete output is at \(saved.linuxPath); read it with file_read only if you need the rest.]"
            }
        }
        if let image = result.image, !(await budget.reserveSlot()) {
            // The model gets the path it asked for, which read_image accepts
            // again; the block's host-side copy is not readable from the guest.
            let placeholder = Self.imagePlaceholderText(data: image,
                originalPath: (arguments["path"] as? String).map(GuestPaths.normalize), snapshotPath: nil)
            result.image = nil; result.mime = nil
            result.text = result.text.isEmpty || !result.success ? placeholder : result.text + "\n\n" + placeholder
        }
        let loop = toolLoopDetector.record(toolName: call.name, params: arguments, result: result.success ? result.text : nil,
            errorMessage: result.success ? nil : result.text, toolCallId: call.id)
        if loop.level == .warning, let message = loop.message { result.text += "\n\n" + message }
        if let truncation {
            result.text += "\n\n<system-reminder>The argument stream for this call was truncated in transit and auto-closed by the client (repair strategy: \(truncation)) before execution. The arguments actually used may be incomplete — verify the result and re-issue the call with complete arguments if anything is missing.</system-reminder>"
        }
        return await invocationOutcome(call, result: result, snapshot: snapshot)
    }

    private func runInvocationShell(_ json: String, call: StreamResult.ToolEntry,
                                    block: @escaping () -> AssistantBlock?) async throws -> InvocationResult {
        let input = parseToolInput(from: json)
        guard !input.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let text = "Error: Missing required 'command' parameter. Please call shell_execute again with a non-empty `command` field."
            block()?.content = text
            return InvocationResult(text: text)
        }
        // Who holds the shell is read once, here: a host that detaches later can't turn this call into the chat's own
        // shell. A conversation that owns its shell (Code) and has no host has none.
        let host = editorHost
        let policy = host?.shellPolicy
        if conversationOwnsShell, let sessionId { ShellScopeRegistry.markOwned(sessionId) }
        if policy == nil, conversationOwnsShell {
            if let sessionId { ShellScopeRegistry.markOwned(sessionId) }
            block()?.content = Self.noShellText
            return InvocationResult(text: Self.noShellText)
        }
        if let command = OffloadPermissionManager.extractOffloadCommand(from: input.command),
           case .denied(let reason) = await OffloadPermissionManager.shared.checkPermission(for: command, sessionId: sessionId, fullCommand: input.command) {
            block()?.content = reason
            return InvocationResult(text: reason)
        }
        if input.delay >= 1 {
            toolDelayWaitCount += 1
            defer { toolDelayWaitCount -= 1 }
            let end = Date().addingTimeInterval(input.delay)
            var displayed = -1
            while Date() < end {
                if Task.isCancelled || commandCancelledByUser { throw CancellationError() }
                let remaining = Int(ceil(end.timeIntervalSinceNow))
                if remaining != displayed {
                    displayed = remaining
                    let value = remaining >= 60 ? String(format: "%d:%02d", remaining / 60, remaining % 60) : "\(remaining)s"
                    if let current = block() {
                        current.content = "⏳ Waiting \(value) before executing..."
                        scrollToBottomSignal.send()
                    }
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            if Task.isCancelled || commandCancelledByUser { throw CancellationError() }
        }
        // An attached host that holds the shell (Code's project shell): its message opens first, as for a host tool,
        // then it decides whether the command runs. Its answer is the output when it says no.
        if let host, let policy {
            openEditorMessage(on: host)
            if let refusal = await EditorToolCall.$id.withValue(call.id, operation: { await policy.preflight(input.command, call.id) }) {
                block()?.content = refusal
                return InvocationResult(text: refusal)
            }
            if Task.isCancelled || commandCancelledByUser { throw CancellationError() }
        }
        let scope: ShellScope
        if let policy {
            // A policy with no scope said no in its preflight; this is the second check.
            guard let projectScope = policy.scope else {
                block()?.content = Self.noShellText
                return InvocationResult(text: Self.noShellText)
            }
            scope = projectScope
        } else {
            scope = .chat
        }
        let before = await snapshotSenkoFiles()
        var pending = [String]()
        var lastFlush = Date.distantPast
        // A Code conversation's output is plain text: no marker in it is acted on (no link opens, nothing is offered),
        // whatever it names. Decided by the stored kind too, failing closed.
        var plainOutput = policy != nil || conversationOwnsShell
        if !plainOutput, let sessionId { plainOutput = await ShellScopeRegistry.owns(sessionId) }
        func strip(_ text: String) -> String {
            if plainOutput { return CodePlainOutput.plain(text) }
            let extracted = SenkoURLMarker.extract(from: text)
            for candidate in extracted.urls {
                if let url = SenkoOpenRecord.acceptedURL(candidate) {
                    SenkoOpenURLBroker.shared.offerRecord(url, scope: "chat:" + (sessionId ?? "none"))
                }
            }
            return extracted.cleaned
        }
        func flush() {
            guard !pending.isEmpty else { return }
            let text = pending.joined(separator: "\n")
            pending.removeAll(keepingCapacity: true)
            lastFlush = Date()
            guard let current = block() else { return }
            var display = current.content.hasSuffix("Executing...") ? text : current.content + "\n" + text
            if display.count > 30_000 { display = "…[output truncated]…\n" + display.suffix(30_000) }
            current.content = display
            scrollToBottomSignal.send()
        }
        #if DEBUG
        CrashReporter.writeToolBreadcrumb("BEGIN id=\(call.id) session=\(sessionId?.prefix(8) ?? "nil") timeout=\(input.timeout) command=\(input.command.prefix(500))")
        #endif
        var result = InvocationResult()
        var exitCode: Int?
        // One connected-service command of this chat at a time (`ConnectedServiceCommands`).
        let serialKey = ConnectedServiceCommands.key(command: input.command, sessionId: sessionId)
        if let serialKey {
            try await ConnectedServiceCommands.waitForSlot(serialKey) { commandCancelledByUser }
        }
        defer { if let serialKey { Task { await ConnectedServiceCommands.slots.give(serialKey) } } }
        do {
            let response = try await executeCommandWithFullOutput(input.command, timeout: input.timeout, scope: scope) { line in
                let cleaned = strip(line)
                if !line.isEmpty && cleaned.isEmpty { return }
                pending.append(cleaned)
                if Date().timeIntervalSince(lastFlush) >= 0.2 { flush() }
            }
            result.text = response.output
            result.success = response.exitCode == 0
            exitCode = response.exitCode
        } catch { result.text = "Error: " + error.localizedDescription }
        flush()
        #if DEBUG
        CrashReporter.writeToolBreadcrumb("END id=\(call.id) session=\(sessionId?.prefix(8) ?? "nil") success=\(result.success)")
        #endif
        if let current = block(), current.content.isEmpty || current.content.hasSuffix("Executing...") {
            let text = strip(result.text).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { current.content = text }
        }
        if commandCancelledByUser {
            result.cancelled = true
            result.text = Self.invocationCancelled + "\n" + result.text
        }
        let after = await snapshotSenkoFiles()
        let changed = after.keys.sorted().filter { before[$0] == nil || after[$0]! > before[$0]! }.compactMap(linuxPathToSenkoURL)
        if !changed.isEmpty { result.text += "\n\n[senko] New/modified files:\n" + changed.map { "  " + $0 }.joined(separator: "\n") }
        result.text = EnvVarRedactor.redactIfEnabled(result.text).0
        if let policy {
            let output = result.text, succeeded = result.success, code = commandCancelledByUser ? nil : exitCode
            await EditorToolCall.$id.withValue(call.id) { await policy.finished(input.command, call.id, output, succeeded, code) }
        }
        return result
    }

    private func runInvocationBrowser(_ json: String, block: () -> AssistantBlock?) async throws -> InvocationResult {
        var response: BrowserActionResult
        // A checkout page still open after the person wrote again is covered too.
        let held = checkoutHold || browserTakeoverIsCheckout, taps = checkoutTaps
        var ran = false
        if browserTakeoverActive {
            // Chosen before the person took over: it must not reach the page they are on.
            let manual = await waitForMidActionTakeover()
            response = BrowserTabPool.takenOver
            response.base64Image = manual?.base64Image
            response.imageFilePath = manual?.imageFilePath
            response.pageURL = manual?.pageURL
        } else if held {
            response = BrowserActionResult(text: CheckoutHold.notRun, success: false)
        } else if let input = BrowserActionInput.parse(from: json) {
            ran = true
            let heldBefore = borrowedTabsInUse()
            do { response = try await browserTabPool.execute(action: input) }
            catch { response = .error(error.localizedDescription) }
            noteBorrowedTabs(before: heldBefore)
        } else { response = .error("Invalid browser_use input. Required: 'action' parameter.") }
        if browserTakeoverActive, let manual = await waitForMidActionTakeover() {
            response = BrowserActionResult(text: response.text + "\n[Browser takeover] User manually operated the browser. Screenshot updated.",
                success: response.success, base64Image: manual.base64Image, imageFilePath: manual.imageFilePath, pageURL: manual.pageURL ?? response.pageURL)
        }
        if held || taps != checkoutTaps {
            // Also what an action already running at the tap brought back: it can be of the page the person pays on.
            if response.text == BrowserTabPool.takenOver.text { ran = false }
            response = BrowserActionResult(text: ran ? CheckoutHold.leftOut : CheckoutHold.notRun, success: ran && response.success)
        }
        block()?.content = response.text
        block()?.imageFilePath = response.imageFilePath
        if let page = response.pageURL { block()?.browserURL = page }
        var result = InvocationResult(text: PromptTags.neutralizeReminders(response.text), success: response.success, page: response.pageURL)
        let session = sessionId ?? "unknown"
        func persist(_ data: Data, name: String) -> String? {
            let directory = Self.senkoBrowserPersistentDir(for: session)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent(name), options: .atomic)
                return Self.senkoBrowserLinuxDir + "/" + name
            } catch { return nil }
        }
        if let encoded = response.base64Image, let data = Data(base64Encoded: encoded) {
            result.image = Self.resizedImageData(data) ?? data
            result.mime = "image/jpeg"
            if let path = persist(data, name: "screenshot_\(Int(Date().timeIntervalSince1970)).jpg") {
                result.imagePath = path
                if let url = linuxPathToSenkoURL(path) { result.text += "\nsenko_url: " + url }
            }
        }
        if let data = response.fetchedFileData, let name = response.fetchedFileName,
           let path = persist(data, name: name), let url = linuxPathToSenkoURL(path) {
            result.text += "\nsenko_url: " + url
        }
        // A download's name can name the person and the order: its report waits for the first action after the hold.
        guard !held, taps == checkoutTaps else { return result }
        var report = BrowserDownloadCenter.shared.agentReport(for: session)
        if report == nil, browserTabPool.activeManager?.hasInflightDownloads == true {
            try? await Task.sleep(for: .milliseconds(500))
            guard taps == checkoutTaps else { return result }
            report = BrowserDownloadCenter.shared.agentReport(for: session)
            if report == nil {
                report = "[browser_downloads] This action triggered a native browser file download that is still starting (filename not yet resolved). It will be saved into /var/senko/workspace/ — do NOT re-download it with curl/wget; check the workspace or the next browser_use result instead."
            }
        }
        if let report { result.text += "\n\n" + report }
        return result
    }

    private func runInvocationImage(_ args: [String: Any], id: String, block: @escaping () -> AssistantBlock?) async -> InvocationResult {
        let path = GuestPaths.normalize(args["path"] as? String ?? "")
        guard let file = await resolveSenkoPath(path), let bytes = try? Data(contentsOf: file), let original = UIImage(data: bytes) else {
            let text = "Error: Could not read image at '\(path)'. Verify the path exists and is a valid image file."
            return InvocationResult(text: text)
        }
        let data = Self.resizedImageData(bytes) ?? original.jpegData(compressionQuality: 0.85) ?? bytes
        let analyzed = UIImage(data: data) ?? original
        let width = Int(original.size.width * original.scale), height = Int(original.size.height * original.scale)
        let smallWidth = Int(analyzed.size.width * analyzed.scale), smallHeight = Int(analyzed.size.height * analyzed.scale)
        var text = "Image loaded successfully.\nPath: \(path)\nOriginal: \(width)x\(height), \(formatBytes(bytes.count))"
        if width != smallWidth || height != smallHeight { text += "\nResized for analysis: \(smallWidth)x\(smallHeight)" }
        text += "\nMIME: image/jpeg"
        let prompt = (args["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = InvocationResult(text: text, success: true)
        if path.hasPrefix("/var/senko/") { result.imagePath = path }
        else if path.hasPrefix("senko://") { result.imagePath = "/var/senko/" + path.dropFirst("senko://".count) }
        if activeModelHasNativeVision {
            result.image = data; result.mime = "image/jpeg"
            if let prompt, !prompt.isEmpty { result.text += "\nRequested focus: " + prompt }
        } else {
            let group = VisionGroupResolver.groupName()
            do {
                let outcome = try await VisionGroupResolver.describe(imageData: data, mimeType: "image/jpeg", customPrompt: prompt,
                    seed: Int(id.hashValue.magnitude % UInt(Int.max))) { attempt in
                    var display = "Reading image \(path) via \(attempt.modelName)"
                    if let group, !group.isEmpty { display += " (\(group))" }
                    if attempt.index > 1 { display += " — attempt \(attempt.index)/\(attempt.total)" }
                    block()?.content = display + "…"
                }
                result.text += "\n\n" + VisionGroupResolver.framedDescription(outcome, groupName: group, question: prompt)
            } catch { result.text += "\n\n" + VisionGroupResolver.failureText(error.localizedDescription) }
        }
        block()?.content = result.text
        block()?.imageFilePath = file.path
        return result
    }

    private func invocationSnapshot(name: String, args: [String: Any], output: String, imagePath: String?,
                                    duration: TimeInterval?, block: () -> AssistantBlock?) async -> ToolSnapshot {
        if ["browser_use", "read_image"].contains(name), let path = block()?.imageFilePath,
           let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let media = await ChatStore.shared.saveMedia(data: data, mimeType: name == "browser_use" ? "image/jpeg" : Self.detectImageMime(data),
                sessionId: sessionId ?? "unknown", originalFileName: name == "browser_use" ? "browser_snapshot.jpg" : (path as NSString).lastPathComponent,
                subdir: name == "browser_use" ? "browser" : "images", linuxPath: imagePath) {
            // A picture that could not be saved falls back to the text snapshot below.
            return ToolSnapshot(type: .image, text: nil, mediaRef: media, duration: duration)
        }
        var text = output
        if name == "browser_use" { text = output.components(separatedBy: "\n").suffix(20).joined(separator: "\n") }
        if ["file_write", "file_edit"].contains(name), let path = args["path"] as? String,
           let file = await resolvePathForDirectRead(path), let contents = try? String(contentsOf: file, encoding: .utf8) {
            text = contents.components(separatedBy: "\n").prefix(200).joined(separator: "\n")
        }
        return ToolSnapshot(type: .text, text: text, mediaRef: nil, duration: duration)
    }
}

// MARK: - Connected-service commands

/// Connected-service commands (`senko-mcp-cli`) of one chat run one at a time.
/// On iOS each shell command runs in its own machine, so parallel calls in one
/// reply would each start their own daemon and their own copy of the service's
/// server inside one shared memory budget. Other tools, and other chats'
/// commands, stay parallel.
enum ConnectedServiceCommands {
    static let slots = ChatCommandSlots()

    /// The chat's serial key when `command` runs the connected-services client
    /// (by name or by path), nil for any other command.
    static func key(command: String, sessionId: String?) -> String? {
        let separators: Set<Character> = [" ", "\t", "\n", ";", "|", "&", "(", ")", "`", "$", "\"", "'", "<", ">"]
        let runsClient = command.split(whereSeparator: { separators.contains($0) })
            .contains { $0.split(separator: "/").last == "senko-mcp-cli" }
        return runsClient ? "chat:" + (sessionId ?? "none") : nil
    }

    /// Waits until the chat's slot is free and takes it. Throws when the run is
    /// stopped while waiting (the task is cancelled or `isCancelled` says so),
    /// so a queued command never starts after Stop.
    @MainActor
    static func waitForSlot(_ key: String, slots: ChatCommandSlots = slots, isCancelled: () -> Bool) async throws {
        while !(await slots.take(key)) {
            if Task.isCancelled || isCancelled() { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

/// Keys in use: one command per key at a time.
actor ChatCommandSlots {
    private var busy: Set<String> = []

    func take(_ key: String) -> Bool { busy.insert(key).inserted }
    func give(_ key: String) { busy.remove(key) }
}
