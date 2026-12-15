import Foundation

// The sentences Code shows for its failures. Core's `CodeFailure` and `CodeCloneFailure` carry no text; the wording is
// the approved mockups' (docs/design/code-proposal, `FAILURES` in mock.js). No sentence ever contains a repository
// address: a clone's address can hold a user name or password. Android twin: code/ui/CodeMessages.kt.

extension CodeCloneFailure {
    /// The notice's first line.
    var title: String {
        switch self {
        case .network: AppLocalized("Connection lost")
        case .authRequired: AppLocalized("Sign-in needed")
        case .notFound: AppLocalized("Repository not found")
        case .tls: AppLocalized("Secure connection failed")
        case .unsupportedUrl: AppLocalized("Address not supported")
        case .tooLarge: AppLocalized("Too large to clone")
        case .nameTaken: AppLocalized("Name already used")
        case .cancelled: AppLocalized("Clone cancelled")
        case .io: AppLocalized("Couldn’t save the project")
        case .hostKeyUnknown: AppLocalized("Machine not trusted yet")
        case .hostKeyChanged: AppLocalized("Machine key changed")
        case .other: AppLocalized("Clone failed")
        }
    }

    /// The notice's sentence; `name` is the project name the person chose (never the address).
    func message(name: String) -> String {
        switch self {
        case .network: AppLocalized("The download stopped before it finished. Check your connection and try again. Nothing was kept.")
        case .authRequired: AppLocalized("This repository is private or needs a sign-in. Connect GitHub in Settings › Integrations and clone it from GitHub. Nothing was kept.")
        case .notFound: AppLocalized("Nothing was found at that address. Check the owner and the name. Nothing was kept.")
        case .tls: AppLocalized("The server’s certificate couldn’t be verified, so the clone stopped. Nothing was kept.")
        case .unsupportedUrl: AppLocalized("Use an https:// address without a user name or password in it. Nothing was kept.")
        case .tooLarge: AppLocalized("This repository is more than Code can clone on this device: over 2 GB, over 500,000 files, or one file over 100 MB. Nothing was kept.")
        case .nameTaken: AppLocalized("A project named \(name) already exists. Choose another name. Nothing was kept.")
        case .cancelled: AppLocalized("You stopped the clone. Nothing was kept.")
        case .io: AppLocalized("This device is out of space or refused the write. Nothing was kept.")
        case .hostKeyUnknown: AppLocalized("Confirm this machine’s fingerprint in Settings › Build machines first. Nothing was kept.")
        case .hostKeyChanged: AppLocalized("This machine’s key isn’t the one you trusted, so the clone stopped. Nothing was kept.")
        case .other: AppLocalized("The clone stopped. Nothing was kept.")
        }
    }

    /// The notice's glyph (docs/design/code/icons.md).
    var symbol: String {
        switch self {
        case .network: "wifi.slash"
        case .authRequired: "key"
        case .notFound: "questionmark.circle"
        case .tls: "exclamationmark.shield"
        case .unsupportedUrl: "link"
        case .tooLarge: "scalemass"
        case .nameTaken: "doc.on.doc"
        case .cancelled: "stop.circle"
        case .io: "externaldrive.badge.exclamationmark"
        case .hostKeyUnknown, .hostKeyChanged: "exclamationmark.shield"
        case .other: "exclamationmark.triangle"
        }
    }

    var accessibilityID: String { "code.clone.failure.\(rawValue)" }
}

extension CodeFailure {
    /// One sentence for an alert. A storage detail is for the log only.
    var message: String {
        switch self {
        case .invalidPath: AppLocalized("That path isn’t inside the project.")
        case .invalidName: AppLocalized("Use a name without slashes that doesn’t start with a dot.")
        case .nameTaken: AppLocalized("Something with that name already exists. Choose another name.")
        case .stale: AppLocalized("The file changed while you were editing. Try again.")
        case .diskChanged: AppLocalized("The file changed on disk. Reload it or keep your version.")
        case .notOpen: AppLocalized("This project isn’t open anymore. Open it again.")
        case .readOnly: AppLocalized("This file is read-only.")
        case .binary: AppLocalized("This file isn’t text, so Code can’t show it.")
        case .limit: AppLocalized("This is more than Code can handle at once.")
        case .busy: AppLocalized("This file is being saved. Try again in a moment.")
        case .inUse: AppLocalized("Close this project first, then try again.")
        case .openElsewhere: AppLocalized("This project is open in another window. Close it there to open it here.")
        case .storage: AppLocalized("Code couldn’t make that change on this device.")
        case .clone(let failure): failure.title
        case .bookmarkStale: AppLocalized("This folder can’t be reached.")
        case .hostKeyUnknown: AppLocalized("This build machine isn’t trusted yet. Check its fingerprint first.")
        case .hostKeyChanged: AppLocalized("This build machine’s key changed, so Senko stopped. Nothing was sent.")
        case .notMirror: AppLocalized("The folder on the build machine isn’t this project’s copy. Nothing was written.")
        case .dirty: CodeGitMessages.saveFirst
        case .git(let error): CodeGitMessages.message(error)
        case .linkInPath: AppLocalized("A folder on the way is now a link, so Code left this file alone.")
        }
    }

    var errorDescription: String? { message }

    /// Any error from Code's operations as a sentence: a `CodeFailure`'s own, or a general one (a bridge error's text
    /// is for the log).
    static func message(for error: Error) -> String {
        (error as? CodeFailure)?.message ?? AppLocalized("Code couldn’t make that change on this device.")
    }
}
