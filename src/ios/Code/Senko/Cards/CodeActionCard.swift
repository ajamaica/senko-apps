import Foundation

/// Something Senko proposed that only the person's tap does: a commit, a push, a pull request, or a command on a build
/// machine (Phase 4 Task 10). The host builds every card from what the engine, the app's settings and GitHub say now
/// (never from text the model wrote, beyond the command, message, title and body it proposes, which the card shows
/// whole), under the host-minted key of the tool call that asked (`CodeCardStore.mint`). The tool call only makes the
/// card; the action runs from the card's own button (`CodeActionCards.confirm`), on the main actor, for exactly what the
/// card shows, once. Kept in `cards.json` with the call's other cards; a card read back from an earlier launch is
/// `restored` and does nothing until it is built again from what is true now (Check again). Android twin:
/// code/senko/cards/CodeActionCard.kt.
struct CodeActionCard: Codable, Equatable {
    enum Kind: String, Codable {
        case commit, push, pullRequest, machineRun
    }

    enum State: String, Codable {
        /// Waiting for the person: the main button is on once the whole card has been on screen.
        case ready
        /// The person's tap is being carried out.
        case working
        case done
        /// The person said no (Cancel, Don't run).
        case declined
        case failed
        /// It can't be done as shown (the branch isn't on GitHub at that commit, the machine changed or went): the
        /// only button is Dismiss.
        case blocked
        /// From an earlier launch: nothing on it acts until Check again builds it from what is true now.
        case restored
    }

    let kind: Kind
    var state: State
    /// Goes up with each rebuild (Check again, or what it showed changed under it): a tap carries the version it was
    /// drawn from, and the whole card must be read again.
    var version: Int
    var commit: Commit?
    var push: Push?
    var pullRequest: PullRequest?
    var machineRun: MachineRun?
    /// What the card says about its state (why it is blocked or failed, what came of it): the host's own words.
    var note: String?
    /// What came of it: the commit's id, the pull request's number.
    var result: String?
    /// The agent's run had ended when the person tapped: what came of it reaches the model with the next message.
    var afterRun: Bool = false
    /// A commit card over a merge started outside Senko (a `.git/MERGE_HEAD` the engine didn't record): it shows no
    /// parents and offers only Discard outside merge state (the person's tap) and Dismiss (fix round 1, I1).
    var outsideMerge: Bool? = nil
    /// What changed when the card's shown values changed under the person (a rebuild, the remote's answer, Check
    /// again): the card says so and its button waits (fix round 2). Nil on a card as first made.
    var changed: Change? = nil

    enum Change: String, Codable {
        case commit, push, commits, pr, machine

        var text: String {
            switch self {
            case .commit: AppLocalized("This card changed: the files, tree or parents to commit. Review it again before you commit.")
            case .push: AppLocalized("This card changed: the remote, the branch or its commit. Review it again.")
            case .commits: AppLocalized("The remote answered: these are the commits to send. Review them before you push.")
            case .pr: AppLocalized("This card changed: the branch, its commit or the base. Review it again.")
            case .machine: AppLocalized("This card changed: the build machine or the command. Review it again.")
            }
        }

        static func of(_ kind: Kind) -> Change {
            switch kind {
            case .commit: .commit
            case .push: .push
            case .pullRequest: .pr
            case .machineRun: .machine
            }
        }
    }

    /// A push card's answer from the remote, after the person's Check what will be sent: what the push would send.
    /// Push is on only with one, for exactly the head it was checked for (fix round 1, I2).
    var pushCheck: PushCheck? = nil

    /// What a push would send, from the remote's own answer (SE_GIT_OUTGOING), never from a ref on disk.
    struct PushCheck: Codable, Equatable {
        /// The remote's branch as the remote answered; nil when it has no such branch.
        let remoteOid: String?
        /// "new", "ahead", "upToDate" or "diverged".
        let state: String
        let commits: [Push.Line]
        let count: Int
        let countExact: Bool
        /// The local commit the check was made for (the card's head then).
        let checkedHead: String
        /// The engine's name for this answer: Push sends only if the list worked out again just before sending has the
        /// same one (`GitPushShown`). Nil on a card saved before it existed: such a card checks again first.
        var digest: String? = nil

        /// Push may go: the remote has the branch's past only, or no such branch.
        var allowsPush: Bool { state == "new" || state == "ahead" }
    }

    /// The key the read-to-end gate and the reveal use: one per version, so a rebuilt card is read again.
    static func readKey(_ cardKey: String, version: Int) -> String { "\(cardKey)#\(version)" }

    struct Commit: Codable, Equatable {
        /// The message the commit gets: Senko's, as the person edited it (read from the store at the tap).
        var message: String
        let author: CodeCommitIdentity
        /// The checked-out branch; nil when HEAD is detached.
        let branch: String?
        /// The tree the index holds (the engine's dry run): the commit is made for exactly this tree.
        let tree: String
        /// The parents in order (the engine's own: HEAD's commit, then each merged one); two or more is a merge.
        let parents: [String]
        let files: [GitCommitPreview.File]
        let filesTruncated: Bool

        var isMerge: Bool { parents.count > 1 }
    }

    struct Push: Codable, Equatable {
        /// The remote's name and the URL the app stores for it (`CodeProjectSettings.remotes`), re-read at the tap.
        let remoteName: String
        let url: String
        let branch: String
        /// The branch's commit: exactly this is pushed (`expect`).
        let head: String
        let setUpstream: Bool

        /// The commits a check lists at most (the engine sends up to 50).
        static let maxCommits = 20

        struct Line: Codable, Equatable {
            let oid: String
            let summary: String
        }
    }

    struct PullRequest: Codable, Equatable {
        /// The github.com repository of the stored remote.
        let owner: String
        let repo: String
        let remoteName: String
        /// The branch, and the commit it is at here and on GitHub.
        let head: String
        let headOid: String
        /// Editable: read from the store at the tap.
        var base: String
        var title: String
        var body: String
        /// The branches the base may be (the repository's default first).
        let bases: [String]
    }

    struct MachineRun: Codable, Equatable {
        let machine: UUID
        /// The machine as it was when the card was made: a change to any of it stops the card.
        let name: String
        let host: String
        let port: Int
        let user: String
        let workFolder: String
        /// The command exactly as it runs there, byte for byte.
        let command: String
        /// `BuildMachineStore.keyEpoch` when the card was made: a host key trusted or forgotten since stops the card.
        let keyEpoch: Int

        var address: String { BuildMachine(id: machine, name: name, host: host, port: port, user: user, workFolder: workFolder).address }

        func matches(_ machine: BuildMachine) -> Bool {
            machine.id == self.machine && machine.name == name && machine.host == host && machine.port == port
                && machine.user == user && machine.workFolder == workFolder
        }
    }
}
