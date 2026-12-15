import SwiftUI

/// What the pull-request sheet will create and what came of it. Loading reads the repository (its default branch is
/// the base) and the account (for the scopes notice): GETs only. The pull request is created only by `open()`, which
/// the sheet calls from the person's own tap, with exactly the repository, head, base, title and body the sheet
/// shows. Android twin: code/git/CodePullRequestSheet.kt.
@MainActor
final class CodePullRequestModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case sending
        case opened(GitHubPull)
        /// One is already open for the branch, at this github.com page (rebuilt by the app).
        case exists(URL)
        case failed(GitHubFailure)
    }

    let owner: String
    let repo: String
    let head: String
    @Published var title: String
    @Published var body: String
    @Published var base: String
    /// The branches the base picker offers: the repository's default first, then the ones given.
    @Published private(set) var bases: [String]
    @Published private(set) var phase = Phase.loading
    @Published private(set) var account: GitHubAccount?

    private let client: GitHubClient
    private let givenBases: [String]

    init(client: GitHubClient, owner: String, repo: String, head: String, bases: [String] = [], title: String = "",
         body: String = "") {
        self.client = client
        self.owner = owner
        self.repo = repo
        self.head = head
        self.title = title
        self.body = body
        givenBases = bases.filter(GitHubNames.isBranch)
        self.bases = givenBases
        base = givenBases.first ?? ""
    }

    /// `owner/repo`, as the sheet shows it.
    var fullName: String { "\(owner)/\(repo)" }

    var canOpen: Bool {
        switch phase {
        case .ready, .failed: break
        default: return false
        }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && GitHubNames.isBranch(base) && base != head
            && GitHubNames.isBranch(head)
    }

    /// The opened pull request's page on github.com (built by the app).
    var pullPage: URL? {
        switch phase {
        case .opened(let pull): CodeGitHub.pullPage(owner: owner, repo: repo, number: pull.number)
        case .exists(let url): url
        default: nil
        }
    }

    func load() async {
        phase = .loading
        do {
            let found = try await client.repository(owner: owner, repo: repo)
            var list = [found.defaultBranch] + givenBases
            var seen = Set<String>()
            list = list.filter { GitHubNames.isBranch($0) && seen.insert($0).inserted }
            bases = list
            if base.isEmpty || !list.contains(base) || base == givenBases.first { base = found.defaultBranch }
            account = try? await client.account()
            phase = .ready
        } catch let failure as GitHubFailure {
            phase = .failed(failure)
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(.network)
        }
    }

    /// Creates the pull request: the sheet's button only.
    func open() async {
        guard canOpen else { return }
        let (title, body, base) = (title, body, base)
        phase = .sending
        do {
            let pull = try await client.createPullRequest(owner: owner, repo: repo, title: title, body: body, head: head, base: base)
            phase = .opened(pull)
        } catch GitHubFailure.prExists(let url) {
            // A page GitHub named becomes a link only as this repository's pull page, rebuilt.
            if let page = CodeGitHub.pullPage(from: url, owner: owner, repo: repo) { phase = .exists(page) }
            else { phase = .failed(.prExists(url: url)) }
        } catch let failure as GitHubFailure {
            phase = .failed(failure)
        } catch {
            phase = .failed(.network)
        }
    }
}

/// New pull request: what will be created (repository, from and into branches, title, body), the base picker
/// (defaulting to the repository's default branch), and Open pull request (`code.github.openPR`), the one thing that
/// creates it. Afterwards, the pull request's number and Open on GitHub. Branch and repository names come from the
/// repository and GitHub: drawn as plain text with hidden characters escaped. ✕ goes to the Duo side rail
/// (`SenkoSheetScaffold`).
struct CodePullRequestSheet: View {
    @StateObject var model: CodePullRequestModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var connecting = false

    var body: some View {
        SenkoSheetScaffold(title: "New pull request", closeID: "code.github.pr.close", close: { dismiss() }) {
            content
        } footer: {
            footer
        }
        .task { if model.phase == .loading { await model.load() } }
        .interactiveDismissDisabled(model.phase == .sending)
        .sheet(isPresented: $connecting, onDismiss: { Task { await model.load() } }) { CodeIntegrationsSheet() }
    }

    @ViewBuilder private var content: some View {
        if case .failed(.notSignedIn) = model.phase {
            CodeGitHubConnectState { connecting = true }
        } else {
            if let account = model.account, !account.missingScopes.isEmpty {
                CodeGitHubScopesNotice(scopes: account.missingScopes, tokenURL: GitHubClient.tokenURL(for: account))
            }
            summary
            switch model.phase {
            case .opened(let pull):
                CodeGitHubNotice(symbol: "checkmark.circle", title: AppLocalized("Pull request #\(pull.number) opened"),
                                 text: AppLocalized("It’s on GitHub now. Checks and reviews show there."))
                    .accessibilityIdentifier("code.github.pr.opened")
            case .exists(let page):
                CodeGitHubNotice(symbol: "arrow.triangle.pull", title: nil, text: CodeGitHub.message(.prExists(url: page)))
                    .accessibilityIdentifier("code.github.pr.exists")
            case .failed(let failure):
                CodeGitHubNotice(symbol: "exclamationmark.triangle", title: AppLocalized("Couldn’t open the pull request"),
                                 text: CodeGitHub.message(failure))
                    .accessibilityIdentifier("code.github.pr.failure")
                fields
            case .loading:
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: 80)
            case .ready, .sending:
                fields
            }
        }
    }

    /// Where it goes: the repository, from which branch into which. Shown before and after the tap.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            summaryRow("Repository", symbol: "book.closed", value: model.fullName, id: "code.github.pr.repo")
            summaryRow("From (branch)", symbol: "arrow.triangle.branch", value: model.head, id: "code.github.pr.head")
            summaryRow("Into (branch)", symbol: "arrow.triangle.merge", value: model.base.isEmpty ? AppLocalized("None") : model.base,
                       id: "code.github.pr.base")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
    }

    /// A label and its value: the value on the label's line when it fits whole, else on its own line under it (never
    /// broken at the slash of `owner/repo`).
    private func summaryRow(_ label: LocalizedStringKey, symbol: String, value: String, id: String) -> some View {
        let shown = Text(verbatim: CodeVisibleText.plain(value))
            .senkoMono(.body).foregroundStyle(SenkoColor.ink)
        let title = Text(label).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(SenkoColor.secondary).frame(width: 20).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    title.frame(minWidth: 90, alignment: .leading)
                    shown.lineLimit(1).keepsLeftToRight()
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    shown.keepsLeftToRight().fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var fields: some View {
        let editable = model.phase != .sending
        if model.bases.count > 1 {
            // The base shows once, in the summary above; this changes it.
            Menu {
                Picker(selection: $model.base) {
                    ForEach(model.bases, id: \.self) { branch in
                        Text(verbatim: CodeVisibleText.plain(branch)).tag(branch)
                    }
                } label: {
                    Label("Into (branch)", systemImage: "arrow.triangle.merge")
                }
            } label: {
                Label("Change base branch", systemImage: "arrow.triangle.swap")
            }
            .menuStyle(.button)
            .buttonStyle(.senko(.secondary))
            .disabled(!editable)
            .accessibilityIdentifier("code.github.pr.basePicker")
        }
        SenkoField("Title (pull request)") {
            TextField("Title (pull request)", text: $model.title)
                .disabled(!editable)
                .accessibilityIdentifier("code.github.pr.title")
        }
        SenkoField("Description (pull request)") {
            TextField("Description (pull request)", text: $model.body, axis: .vertical)
                .lineLimit(4...12)
                .padding(.vertical, 12)
                .disabled(!editable)
                .accessibilityIdentifier("code.github.pr.body")
        }
    }

    @ViewBuilder private var footer: some View {
        if let page = model.pullPage {
            Button { openURL(page) } label: {
                Label("Open on GitHub", systemImage: "arrow.up.forward.square").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .accessibilityIdentifier("code.github.pr.view")
        } else if case .failed(.notSignedIn) = model.phase {
            EmptyView()
        } else {
            Button { Task { await model.open() } } label: {
                Label("Open pull request", systemImage: "arrow.triangle.pull").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .disabled(!model.canOpen)
            .accessibilityIdentifier("code.github.openPR")
        }
    }
}
