import Foundation

/// The Git tab's sentences. None of them holds anything from the repository or a remote (no path, branch, message or
/// address): those are shown beside them, through `CodeVisibleText`. Android twin: code/git/CodeGitMessages.kt.
enum CodeGitMessages {
    static var saveFirst: String { AppLocalized("Save open files first. Git would change files that have unsaved edits.") }

    /// One sentence for a refusal or a job's failure, by its code.
    static func message(_ error: CodeGitError) -> String {
        switch error.code {
        case "notRepo": AppLocalized("This folder has no Git repository of its own.")
        case "unsafeRepo": AppLocalized("Code won’t work on this repository: something in its .git folder isn’t safe to use.")
        case "conflict": AppLocalized("Changes in these files are in the way. Commit or stash them first.")
        case "staleHunk": AppLocalized("The file changed meanwhile. Its changes were read again.")
        case "nothingToCommit": AppLocalized("There’s nothing to commit or put away.")
        case "checkoutIncomplete": AppLocalized("Switching stopped partway. Some files were left changed.")
        case "markersRemain": AppLocalized("Conflict markers are still in the file. Edit them out first.")
        case "notMerging", "merging": AppLocalized("A merge is in progress. Commit it or abort it first.")
        case "badRemote": AppLocalized("Code doesn’t use this remote’s address. Use an https:// or SSH address.")
        case "auth": AppLocalized("The remote wants a sign-in Senko doesn’t have, or refused it.")
        case "network", "unsupportedUrl": AppLocalized("Couldn’t reach the remote, or it sent Code somewhere else. Nothing was changed.")
        case "tls": AppLocalized("The remote’s certificate couldn’t be verified. Nothing was changed.")
        case "notFound": AppLocalized("Nothing was found at the remote’s address, or it has no such branch.")
        case "rejected": AppLocalized("The remote has commits this branch doesn’t. Pull first, then push.")
        case "stale": AppLocalized("The branch changed since you looked. It was read again: check it, then push.")
        case "tooLarge": AppLocalized("The remote sent more than Code can take.")
        case "cancelled": AppLocalized("Stopped.")
        case "noJob": AppLocalized("Code lost track of that, so it can’t tell whether it finished. The branch was read again.")
        case "outsideMerge": outsideMerge
        default: AppLocalized("Git couldn’t do that.")
        }
    }

    /// The form's Commit found the index, parents or branch changed since the form showed them: nothing was committed.
    static var commitStale: String {
        AppLocalized("What’s staged changed since it was shown. It was read again: check it, then commit.")
    }

    /// An SSH remote's host key met by a fetch, pull or push (its sheet asks; this stays under the header).
    static func hostKey(_ question: GitHostKeyQuestion) -> String {
        switch question {
        case .unknown: AppLocalized("This server isn’t trusted yet. Check its fingerprint first. Nothing was sent.")
        case .changed: AppLocalized("This server’s key changed, so Senko stopped. Nothing was sent.")
        }
    }

    static var hostKeyTrusted: String { AppLocalized("The server’s key is saved. Tap Pull or Push again.") }
    static var hostKeyForgotten: String {
        AppLocalized("The saved key is gone. Try again to check the server’s new fingerprint.")
    }
    static var hostKeyNotSaved: String { AppLocalized("The server’s key couldn’t be saved. Try again.") }

    /// A pull with "Fast-forward only" whose branches went separate ways.
    static var pullDiverged: String { AppLocalized("The branches went separate ways. Pull with Merge to join them.") }
    /// A pull whose branches share no commit here (a shallow history).
    static var noSharedHistory: String { AppLocalized("These branches share no history here. Fetch the full history first.") }
    /// A `.git/MERGE_HEAD` Senko's own pull didn't make (the Git tab's commit form and a commit card).
    static var outsideMerge: String {
        AppLocalized("A merge was started outside Senko. Its parents aren’t used: discard its state, then commit.")
    }
    static var noRemote: String { AppLocalized("This project has no remote yet.") }
}
