import CryptoKit
import SwiftUI

/// The repositories the GitHub account can reach, for "Clone from GitHub": the account first (signed out shows the
/// Connect GitHub state, a classic token missing a scope shows the scopes notice), then pages of 100, most recently
/// pushed first, searched by name on the device. Every request is a GET (`GitHubClient`). Android twin:
/// code/git/CodeRepoPicker.kt.
@MainActor
final class CodeRepoPickerModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case notSignedIn
        case failed(GitHubFailure)
        case ready
    }

    @Published private(set) var phase = Phase.loading
    @Published private(set) var account: GitHubAccount?
    @Published private(set) var repos: [GitHubRepo] = []
    /// The next page to ask for; nil after the last.
    @Published private(set) var next: Int?
    @Published private(set) var loadingMore = false
    @Published private(set) var moreFailure: GitHubFailure?
    @Published var query = ""

    private let client: GitHubClient

    init(client: GitHubClient) { self.client = client }

    /// The repositories whose `owner/name` holds the query (ignoring case and outer spaces).
    var shown: [GitHubRepo] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return repos }
        return repos.filter { $0.fullName.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// The scopes a classic token lacks (none for a fine-grained one).
    var missingScopes: Set<String> { account?.missingScopes ?? [] }

    func load() async {
        phase = .loading
        repos = []
        next = nil
        moreFailure = nil
        do {
            let account = try await client.account()
            self.account = account
            let page = try await client.repos(page: 1)
            repos = page.repos
            next = page.next
            phase = .ready
        } catch let failure as GitHubFailure {
            phase = failure == .notSignedIn ? .notSignedIn : .failed(failure)
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(.network)
        }
    }

    func loadMore() async {
        guard let page = next, !loadingMore, phase == .ready else { return }
        loadingMore = true
        moreFailure = nil
        defer { loadingMore = false }
        do {
            let answer = try await client.repos(page: page)
            let known = Set(repos.map(\.id))
            repos += answer.repos.filter { !known.contains($0.id) }
            next = answer.next
        } catch let failure as GitHubFailure {
            if failure == .notSignedIn { phase = .notSignedIn } else { moreFailure = failure }
        } catch {
            moreFailure = .network
        }
    }
}

/// "Clone from GitHub"'s list: the scopes notice, a search field, the repositories (test ids
/// `code.github.repo.<fullName>`) and Load more; signed out, the Connect GitHub state. Lives in the clone sheet, whose
/// ✕ (and the Duo side rail) it shares. Names come from GitHub: drawn as plain text with hidden characters escaped.
struct CodeRepoPicker: View {
    @ObservedObject var model: CodeRepoPickerModel
    let pick: (GitHubRepo) -> Void
    @State private var connecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.phase {
            case .loading:
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: 120)
                    .accessibilityIdentifier("code.github.loading")
            case .notSignedIn:
                CodeGitHubConnectState { connecting = true }
            case .failed(let failure):
                CodeGitHubNotice(symbol: "exclamationmark.triangle", title: AppLocalized("Couldn’t load your repositories"),
                                 text: CodeGitHub.message(failure))
                    .accessibilityIdentifier("code.github.failure")
                Button { Task { await model.load() } } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier("code.github.retry")
            case .ready:
                ready
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.github.repoPicker")
        .task { if model.phase == .loading, model.account == nil { await model.load() } }
        .sheet(isPresented: $connecting, onDismiss: { Task { await model.load() } }) { CodeIntegrationsSheet() }
    }

    @ViewBuilder private var ready: some View {
        if !model.missingScopes.isEmpty {
            CodeGitHubScopesNotice(scopes: model.missingScopes, tokenURL: GitHubClient.tokenURL(for: model.account))
        }
        SenkoField("Search repositories") {
            TextField("Search repositories", text: $model.query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("code.github.search")
        }
        let shown = model.shown
        if shown.isEmpty {
            Text(verbatim: model.repos.isEmpty ? AppLocalized("This account has no repositories yet.")
                 : AppLocalized("No repositories match."))
                .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .accessibilityIdentifier("code.github.empty")
        } else {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, repo in
                    if index > 0 { Divider().overlay(SenkoColor.line) }
                    row(repo)
                }
            }
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        }
        if let failure = model.moreFailure {
            Text(verbatim: CodeGitHub.message(failure))
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
        if model.next != nil {
            Button { Task { await model.loadMore() } } label: {
                Label("Load more", systemImage: "arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.secondary))
            .disabled(model.loadingMore)
            .accessibilityIdentifier("code.github.more")
        }
    }

    private func row(_ repo: GitHubRepo) -> some View {
        Button { pick(repo) } label: {
            HStack(spacing: 12) {
                Image(systemName: repo.isPrivate ? "lock" : "book.closed")
                    .senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary).frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: CodeVisibleText.plain(repo.fullName))
                        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .keepsLeftToRight()
                    HStack(spacing: 6) {
                        Label { Text(verbatim: CodeVisibleText.plain(repo.defaultBranch)) } icon: {
                            Image(systemName: "arrow.triangle.branch")
                        }
                        if repo.isPrivate { Text("Private (repository)") }
                    }
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 8)
                // What the row does, with its word (the whole row is the button: this is not a button of its own).
                Label("Clone", systemImage: "arrow.down.circle").labelStyle(.titleAndIcon)
                    .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ember)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Clones this repository"))
        .accessibilityIdentifier("code.github.repo.\(repo.fullName)")
    }
}

/// Connect GitHub from Code: Settings › Integrations as a sheet stacked on the clone or pull-request sheet, with its own
/// ✕ (in the Duo side rail when it shows) and no editor toolbar role. The presenter reads the account again when it closes.
struct CodeIntegrationsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { IntegrationsView(close: { dismiss() }) }
            .tint(SenkoColor.ember)
    }
}

/// Signed out of GitHub: what Code needs, and Connect GitHub (Settings › Integrations).
struct CodeGitHubConnectState: View {
    let connect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CodeGitHubNotice(symbol: "person.crop.circle.badge.questionmark", title: AppLocalized("GitHub isn’t connected"),
                             text: AppLocalized("Connect your GitHub account in Settings › Integrations to see your repositories here."))
            Button(action: connect) { Label("Connect GitHub", systemImage: "link").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary))
                .accessibilityIdentifier("code.github.connect")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.github.signedOut")
    }
}

/// A classic token without the scopes Code needs: which ones (by GitHub's names only, never the token), and Create
/// token, which opens GitHub's token page with them ticked.
struct CodeGitHubScopesNotice: View {
    let scopes: Set<String>
    let tokenURL: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CodeGitHubNotice(symbol: "key", title: AppLocalized("More access needed"),
                             text: AppLocalized("Your GitHub token is missing these scopes: \(CodeGitHub.scopesText(scopes)). Make a new token with them, then replace the saved one in Settings › Integrations."))
            Button { openURL(tokenURL) } label: { Label("Create token", systemImage: "key") }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("code.github.createToken")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.github.scopes")
    }
}

/// The GitHub screens' notice: a glyph, a title and one sentence on a tinted card (the clone sheet's look).
struct CodeGitHubNotice: View {
    let symbol: String
    let title: String?
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if let title {
                    Text(verbatim: title).senkoType(.body, emphasis: true)
                }
                Text(verbatim: text).senkoType(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(SenkoColor.ink)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(SenkoColor.ember.opacity(SenkoOpacity.bannerTint), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember.opacity(0.22), lineWidth: SenkoBorder.regular))
        .accessibilityElement(children: .combine)
    }
}

/// Settings › Integrations, on the GitHub row while Code is on: the scopes notice when the saved classic token lacks
/// one Code needs, asked of GitHub when the saved token changes. Nothing shows with Code off, while signed out, or on
/// any failure.
@MainActor
enum CodeGitHubIntegrationNotice {
    struct Missing: Equatable {
        let scopes: Set<String>
        let url: URL
    }

    /// Changes when the saved GitHub token does (a hash; nil with none saved or Code off), so the account is read again.
    static func tokenFingerprint(_ integrations: [ServiceIntegration], store: EnvVarStore) -> String? {
        #if DEBUG
        if CodeGitHubFixtures.launchFolder != nil { return CodeGitHubFixtures.token }
        #endif
        guard CodeFeature.isEnabled, let github = integrations.first(where: { $0.id == "github" }),
              let key = IntegrationEnvironment.key(for: github, store: store), let token = store.value(forKey: key) else { return nil }
        return SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func missing(_ integrations: [ServiceIntegration], store: EnvVarStore) async -> Missing? {
        guard tokenFingerprint(integrations, store: store) != nil,
              let account = try? await CodeGitHub.client().account(), !account.missingScopes.isEmpty else { return nil }
        return Missing(scopes: account.missingScopes, url: GitHubClient.tokenURL(for: account))
    }
}
