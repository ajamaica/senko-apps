import Foundation

extension AIChatViewModel {
    struct CommandResult: Sendable {
        let output: String
        let exitCode: Int
        /// Guest paths of the regular files in mounted folders that the command left new or changed, sorted.
        var changedFiles: [String] = []
    }

    func executeCommand(_ command: String, timeout: TimeInterval? = nil, scope: ShellScope = .chat,
                        lineCallback: @escaping (String) -> Void) async throws -> CommandResult {
        try await executeShellRequest(command, timeout: timeout, completeOutput: false, scope: scope, lineCallback: lineCallback)
    }

    /// The tool pipeline saves this result before applying its display limit.
    func executeCommandWithFullOutput(_ command: String, timeout: TimeInterval? = nil, scope: ShellScope = .chat,
                                     lineCallback: @escaping (String) -> Void) async throws -> CommandResult {
        try await executeShellRequest(command, timeout: timeout, completeOutput: true, scope: scope, lineCallback: lineCallback)
    }

    /// `scope` reaches every command this runs, `OnDemandBash`'s probe and install included.
    private func executeShellRequest(_ command: String, timeout: TimeInterval?, completeOutput: Bool, scope requested: ShellScope,
                                     lineCallback: @escaping (String) -> Void) async throws -> CommandResult {
        guard let sessionId else { return CommandResult(output: "Error: no session", exitCode: -1) }
        // The conversation decides the scope: a caller asking for the chat's shell gets the project's in a Code
        // conversation, and nothing at all when that conversation has no shell now.
        let scope: ShellScope
        if case .codeProject = requested {
            scope = requested
        } else if let resolved = conversationShellScope() {
            scope = resolved
        } else {
            ShellScopeRegistry.markOwned(sessionId)
            return CommandResult(output: Self.noShellText, exitCode: 126)
        }
        if case .codeProject = scope { ShellScopeRegistry.markOwned(sessionId) }
        let budget = timeout ?? defaultCommandTimeout
        let detection = BashismDetector.detect(command)
        let execute: (String) async throws -> CommandResult = { script in
            try await self.runRecordedShell(script, session: sessionId, timeout: budget,
                                            completeOutput: completeOutput, scope: scope, lineCallback: lineCallback)
        }
        guard detection.needsBash else { return try await execute(command) }
        let installer = OnDemandBash.Executor { script, seconds in
            do {
                return try await self.runRecordedShell(script, session: sessionId, timeout: seconds,
                                                      completeOutput: false, scope: scope, lineCallback: { _ in }).exitCode
            } catch { return -1 }
        }
        // A Code project's shell can only look for bash: its runtime view can't write system folders.
        let mayInstall: Bool = { if case .codeProject = scope { return false }; return true }()
        let availability = await OnDemandBash.shared.ensureBash(executor: installer, mayInstall: mayInstall)
        switch availability {
        case .unavailable(let reason):
            let result = try await execute(command)
            if (result.exitCode != 0 || detection.hasSilent),
               let reminder = BashismReminder.build(hits: detection.hits, installFailure: reason) {
                return CommandResult(output: result.output + "\n\n" + reminder, exitCode: result.exitCode,
                                     changedFiles: result.changedFiles)
            }
            return result
        case .available:
            guard detection.mustSwitchInterpreter else { return try await execute(command) }
        }
        let wrapped = Self.bashScriptInvocation(command)
        for attempt in 0..<2 {
            let result = try await execute(wrapped)
            guard result.exitCode == 119 || result.exitCode == (119 << 8) else { return result }
            await OnDemandBash.shared.markDisappeared()
            if attempt == 0, case .available = await OnDemandBash.shared.ensureBash(executor: installer, mayInstall: mayInstall) { continue }
            break
        }
        return try await execute(command)
    }

    private func runRecordedShell(_ script: String, session: String, timeout: TimeInterval,
                                  completeOutput: Bool, scope: ShellScope, lineCallback: @escaping (String) -> Void) async throws -> CommandResult {
        let index = await ShellCommandRingBuffer.shared.didStart(command: script, sessionId: session)
        do {
            let response = try await ExecutionCoordinator.shared.execute(sessionId: session, command: script,
                timeout: timeout, runID: intentRun?.record.id, scope: scope, lineCallback: lineCallback,
                pidCallback: { [weak self] pid in
                    Task { @MainActor [weak self] in
                        self?.runningCommandPid = pid
                        self?.commandStartTime = pid > 0 ? Date() : nil
                    }
                })
            await ShellCommandRingBuffer.shared.didExit(index: index, exitCode: response.exitCode)
            // Command output can't carry the app's own <system-reminder> tag.
            let cleaned = PromptTags.neutralizeReminders(Self.sanitizeTerminalOutput(response.output))
            return CommandResult(output: completeOutput ? cleaned : TerminalOutput.clipped(cleaned, limit: toolResultCharacterLimit),
                                 exitCode: response.exitCode, changedFiles: response.changedFiles)
        } catch {
            await ShellCommandRingBuffer.shared.didAbort(index: index)
            throw error
        }
    }

    static func sanitizeTerminalOutput(_ raw: String) -> String { TerminalOutput.cleaned(raw) }

    static func bashScriptInvocation(_ command: String) -> String {
        let encoded = Data((command + "\n").utf8).base64EncodedString()
        return """
        command -v bash >/dev/null 2>&1 || exit 119
        senko_script=$(mktemp "/tmp/senko-bash-$$.XXXXXX") || exit 1
        trap 'rm -f "$senko_script"' EXIT
        printf '%s' '\(encoded)' | base64 -d > "$senko_script" || exit 1
        bash "$senko_script"
        """
    }
}
