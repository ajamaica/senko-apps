import Foundation

/// The trust table (spec §4.4) for what Senko does in a Code project. Reading, searching and editing never ask (edits get
/// a diff card with Undo). A shell command asks when the engine's classifier (`SE_CLASSIFY_COMMAND`, default deny) finds
/// a risk: commit, push, opening a PR, deleting files, rewriting history, installing packages, or `unparsed` (it can't
/// tell what runs). Deleting a file always asks. Build machines ask once per project. This guards against mistakes and
/// plausible risky commands, not a hostile agent: project commands (`npm test`, `make`, `python x.py`) run project code
/// without asking. Android twin: code/senko/CodeTrust.kt.
enum CodeTrust {
    /// What a shell command needs: nothing (it runs), or the person's yes for these risks.
    enum ShellAction: Equatable {
        case run
        case ask([CodeRisk])
    }

    /// Classifies `command` as it would run in the project root (script files it runs are read from there). Any failure
    /// of the classifier (too long, the project closing) asks, as `unparsed`. Off the main thread.
    /// The classifier call itself can't be cancelled (it is short and bounded: 64 KiB, 32 script files); a Stop that comes
    /// meanwhile is honoured by the broker and the pipeline's cancel check right after, so nothing runs.
    static func action(forShell command: String, session: CodeSession) async -> ShellAction {
        let result = await Task.detached(priority: .userInitiated) { Result { try session.classify(command) } }.value
        switch result {
        case .success(let risks): return risks.isEmpty ? .run : .ask(risks)
        case .failure: return .ask([.unparsed])
        }
    }

    /// The model's words for what a denied command would have done. English: only the model reads it.
    static func describe(_ risks: [CodeRisk]) -> String {
        // l10n-ok: model-only text.
        let words = risks.map { risk -> String in
            switch risk {
            case .commit: return "a commit"
            case .push: return "a push"
            case .openPr: return "opening a pull request"
            case .deleteFiles: return "deleting files"
            case .rewriteHistory: return "rewriting git history"
            case .installPackages: return "installing packages"
            case .unparsed: return "a command Senko can't check"
            }
        }
        return words.joined(separator: ", ")
    }
}

extension CodeRisk {
    /// One line for the person under a command that asks (the approval bar now, Task 7's card later): what the command
    /// does that Senko asks about. It describes the command; it doesn't promise the check catches everything.
    var explanation: String {
        switch self {
        case .commit: AppLocalized("This makes a git commit.")
        case .push: AppLocalized("This pushes to a remote.")
        case .openPr: AppLocalized("This opens a pull request.")
        case .deleteFiles: AppLocalized("This deletes files.")
        case .rewriteHistory: AppLocalized("This rewrites git history.")
        case .installPackages: AppLocalized("This installs packages.")
        case .unparsed: AppLocalized("Senko can’t tell what this command does. Allow it only if you know what it does.")
        }
    }
}
