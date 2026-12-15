import Foundation

/// Where a Code project's chat comes from: the project's own chat (ViewModelCache); in DEBUG with `-codeAskFake YES`
/// (UI tests, screenshots), a scripted chat model; with `NOMODEL`, a chat with no model set up. Android twin: the
/// `codeAskFake` extra on CodeActivity.
@MainActor
enum CodeAskLaunch {
    /// The project's chat for `ref`: the scripted one, or nil to leave EditorChatSession's own default.
    static func loadVM() -> ((DocumentRef) async -> AIChatViewModel)? {
        #if DEBUG
        if let mode = fakeMode, mode == "YES" || mode == "NOMODEL" {
            return ScriptedEditorChatProvider.loadVM(mode: mode, app: "code", displayName: "Code") { ScriptedEditorTurns.code($0) }
        }
        #endif
        return nil
    }

    #if DEBUG
    /// `-codeAskFake YES|NOMODEL`.
    static var fakeMode: String? { ScriptedEditorChatProvider.launchValue("-codeAskFake") }
    #endif
}

#if DEBUG
extension ScriptedEditorTurns {
    /// Code's UI-test answers. A message with `#run` runs a short command (`shell_execute`), one with `#check` a command
    /// the classifier can't read (it asks first), one with `#long` a 60-line one that asks, one with `#typing` streams for a while before its edit, one with `#fixtures` shows the commit and checks fixtures
    /// (`-codeCardFixtures YES`), one with `#lsp` asks the language server (`lsp_diagnostics` on app.py). Any other message reads README.md (`file_read`), then edits it (`file_edit`, adding a
    /// line after its title), then streams a reply slowly enough (about 6 s) for a UI test to type meanwhile. Each step
    /// goes on whatever the call answered.
    static func code(_ messages: [AgentMessage]) -> [AgentStreamEvent] {
        let ask = lastAsk(messages)
        let results = resultIDs(messages)
        if ask.contains("#run") { // l10n-ok: a test marker
            guard results.isEmpty else { return say(["The ", "command ", "ran. ", "Its ", "output ", "is ", "on ", "the ", "card."]) } // l10n-ok: a scripted test reply
            return call("shell_execute", ["command": "printf 'Compiling senko\\nLinking\\nAll 12 tests passed\\n' && ls", "tool_title": "Run the tests"], // l10n-ok: a scripted test call
                        idPrefix: "code-run-")
        }
        if ask.contains("#long") { // l10n-ok: a test marker
            guard results.isEmpty else { return say(["Done."]) } // l10n-ok: a scripted test reply
            // 60 lines the classifier can't read: taller than the transcript, so Allow waits for a scroll to the end.
            let lines = ["eval \"$(printf 'echo cleaned')\""] + (2...60).map { "echo step \($0)" } // l10n-ok: a scripted test call
            return call("shell_execute", ["command": lines.joined(separator: "\n"), "tool_title": "Clean everything"], // l10n-ok: a scripted test call
                        idPrefix: "code-long-")
        }
        if ask.contains("#check") { // l10n-ok: a test marker
            guard results.isEmpty else { return say(["Done. ", "I ", "waited ", "for ", "your ", "answer."]) } // l10n-ok: a scripted test reply
            return call("shell_execute", ["command": "eval \"$(printf 'echo cleaned')\"", "tool_title": "Clean the build"], // l10n-ok: a scripted test call
                        idPrefix: "code-check-")
        }
        // Phase 4 Task 10: the real tools behind cards (`-codeGitSeed repo,changes`, `-codeRunMachine`).
        if ask.contains("#commit") { // l10n-ok: a test marker
            guard results.isEmpty else { return say(["Done."]) } // l10n-ok: a scripted test reply
            return call("git_commit", ["message": "Describe the repo\n\nEdited the README and added notes.", "paths": "README.md\nnotes.txt", // l10n-ok: a scripted test call
                                       "tool_title": "Commit the changes"], idPrefix: "code-commit-") // l10n-ok: a scripted test call
        }
        if ask.contains("#machine") { // l10n-ok: a test marker
            guard results.isEmpty else { return say(["Done."]) } // l10n-ok: a scripted test reply
            let lines = ["swift build"] + (2...40).map { "echo step \($0)" } + ["swift test --parallel # the end"] // l10n-ok: a scripted test call
            return call("build_machine_run", ["command": lines.joined(separator: "\n"), "tool_title": "Run the tests on the Mac"], // l10n-ok: a scripted test call
                        idPrefix: "code-machine-")
        }
        // Phase 5 Task 10: a question to the language server (`-codeServerSeed YES`): the start card while none runs,
        // the lookup card once one does.
        if ask.contains("#lsp") { // l10n-ok: a test marker
            guard results.isEmpty else { return say(["Done."]) } // l10n-ok: a scripted test reply
            return call("lsp_diagnostics", ["path": "app.py", "tool_title": "Check app.py"], idPrefix: "code-lsp-") // l10n-ok: a scripted test call
        }
        if ask.contains("#cards") { // l10n-ok: a test marker
            // One card a turn: the next after the one just answered.
            let order = ["merge", "mergeoutside", "push", "pushstale", "pr", "prblocked"]
            let done = results.first.flatMap { last in order.lastIndex { last.hasPrefix("code-fixture-\($0)-") } }
            let next = done.map { $0 + 1 } ?? 0
            if next < order.count {
                return call("code_fixture", ["tool_title": "Card"], idPrefix: "code-fixture-\(order[next])-") // l10n-ok: a test fixture
            }
            return say(["Here ", "are ", "the ", "cards."]) // l10n-ok: a scripted test reply
        }
        if ask.contains("#fixtures") { // l10n-ok: a test marker
            if results.isEmpty { return call("code_fixture", ["tool_title": "Commit"], idPrefix: "code-fixture-commit-") } // l10n-ok: a test fixture
            if results.count == 1, results[0].hasPrefix("code-fixture-commit") {
                return call("code_fixture", ["tool_title": "Checks"], idPrefix: "code-fixture-checks-") // l10n-ok: a test fixture
            }
            return say(["Here ", "are ", "the ", "commit ", "and ", "its ", "checks."]) // l10n-ok: a scripted test reply
        }
        guard let result = results.first else {
            return call("file_read", ["path": "README.md"], idPrefix: "code-read-")
        }
        if result.hasPrefix("code-read-") {
            // `#typing`: about 40 s of text first, so a UI test types in the file before the edit comes.
            let lead = ask.contains("#typing") // l10n-ok: a test marker
                ? say(Array(repeating: "Reading ", count: 160)).filter { if case .done = $0 { return false } else { return true } } : []
            return lead + call("file_edit", ["path": "README.md", "old_string": "\n", "new_string": "\n\nEdited by Senko.\n"], // l10n-ok: a scripted test edit
                        idPrefix: "code-edit-")
        }
        let reply = "I read README.md and added a line under its title. Have a look in Code, and tap Undo here if you want it back the way it was." // l10n-ok: a scripted test reply
        return say(reply.split(separator: " ").map { "\($0) " })
    }

    /// The person's newest message (its text, context note included), skipping turns that only carry tool results.
    static func lastAsk(_ messages: [AgentMessage]) -> String {
        for message in messages.reversed() where message.role == .user && !EditorContextNote.isNoteOnly(message) {
            let texts = message.parts.compactMap { part -> String? in if case .text(let t) = part { return t } else { return nil } }
            let carriesResult = message.parts.contains { if case .toolResult = $0 { return true } else { return false } }
            if !carriesResult, !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        return ""
    }
}
#endif
