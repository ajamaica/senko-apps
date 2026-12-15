import SwiftUI

/// + › Clone from URL: a repository address, a project name taken from it, then the clone's progress and phases, or
/// one sentence for each failure (`CodeCloneFailure`). The address never appears in a message or the log: it can hold
/// a user name or password. Clone from GitHub switches the sheet to the account's repositories (`CodeRepoPicker`): a
/// tap clones that one with the GitHub token (`"auth":"github"`), named after it. Android twin:
/// code/ui/CodeCloneDialog.kt.
struct CodeCloneSheet: View {
    /// Names the library already uses (`CodeCoordinator.libraryNames`).
    let taken: Set<String>
    /// Starts the clone (`CodeCoordinator.clone`).
    let clone: (_ url: String, _ name: String) async -> AsyncThrowingStream<CodeCloneState, Error>
    /// Starts a clone with the GitHub token, keeping `identity` as the project's commit identity; nil hides Clone from
    /// GitHub.
    var cloneFromGitHub: ((_ url: String, _ name: String, _ identity: CodeCommitIdentity?) async
        -> AsyncThrowingStream<CodeCloneState, Error>)? = nil
    /// The finished clone's project name.
    let onCloned: (String) -> Void

    private enum Mode { case url, github }

    private enum Phase: Equatable {
        case idle
        case running(CodeCloneState)
        case failed(CodeCloneFailure)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var name = ""
    @State private var nameEdited = false
    @State private var phase = Phase.idle
    @State private var task: Task<Void, Never>?
    @State private var mode = Mode.url
    /// The repository Clone from GitHub is cloning (or last tried).
    @State private var chosen: GitHubRepo?
    @StateObject private var picker = CodeRepoPickerModel(client: CodeGitHub.client())

    private var running: Bool { if case .running = phase { true } else { false } }

    var body: some View {
        SenkoSheetScaffold(title: mode == .github ? "Clone from GitHub" : "Clone from URL", closeID: "code.clone.close", close: close) {
            if mode == .github { github } else { address }
        } footer: {
            footer
        }
        .onChange(of: url) { _, value in
            if !nameEdited { name = Self.suggestedName(for: value, taken: taken) }
            if case .failed = phase { phase = .idle }
        }
        .onChange(of: name) { _, _ in if case .failed = phase, mode == .url { phase = .idle } }
        .interactiveDismissDisabled(running)
        .onDisappear { task?.cancel() }
    }

    // MARK: Clone from GitHub

    @ViewBuilder private var github: some View {
        if case .running(let state) = phase, let chosen {
            Label { Text(verbatim: CodeVisibleText.plain(chosen.fullName)).keepsLeftToRight() } icon: {
                Image(systemName: chosen.isPrivate ? "lock" : "book.closed")
            }
            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
            .accessibilityIdentifier("code.clone.repo")
            progress(state)
        } else {
            if case .failed(let failure) = phase {
                notice(symbol: failure.symbol, title: failure.title, text: failureText(failure))
                    .accessibilityIdentifier(failure.accessibilityID)
            }
            CodeRepoPicker(model: picker) { repo in startGitHub(repo) }
        }
    }

    private func startGitHub(_ repo: GitHubRepo) {
        guard !running, let cloneFromGitHub else { return }
        let project = Self.freeName(repo.name, taken: taken)
        guard !project.isEmpty else { return }
        chosen = repo
        name = project
        let address = CodeGitHub.cloneURL(repo)
        let identity = picker.account.map(CodeGitHub.identity)
        follow(project) { await cloneFromGitHub(address, project, identity) }
    }

    // MARK: Clone from URL

    @ViewBuilder private var address: some View {
            if cloneFromGitHub != nil {
                Button { switchMode(.github) } label: {
                    Label("Clone from GitHub", systemImage: "books.vertical").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.secondary))
                .disabled(running)
                .accessibilityIdentifier("code.clone.fromGitHub")
            }
            SenkoField("Repository address") {
                TextField("Repository address", text: $url, prompt: Text(verbatim: "https://"))
                    .senkoMono(.headline, plain: true)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .lineLimit(1).truncationMode(.tail)
                    .keepsLeftToRight()
                    .disabled(running)
                    .accessibilityIdentifier("code.clone.url")
            }
            SenkoField("Project name") {
                TextField("Project name", text: Binding(get: { name }, set: { name = $0; nameEdited = true }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(running)
                    .accessibilityIdentifier("code.clone.name")
            }
            status
    }

    private func switchMode(_ next: Mode) {
        guard !running else { return }
        mode = next
        phase = .idle
        if next == .url { name = nameEdited ? name : Self.suggestedName(for: url, taken: taken) }
    }

    /// The failure's sentence; a GitHub clone that needed a sign-in it didn't get points at the token instead.
    private func failureText(_ failure: CodeCloneFailure) -> String {
        if mode == .github, failure == .authRequired {
            return AppLocalized("GitHub refused access to this repository. Check the token in Settings › Integrations. Nothing was kept.")
        }
        return failure.message(name: name)
    }

    // MARK: Status

    @ViewBuilder private var status: some View {
        switch phase {
        case .idle:
            notice(symbol: "info.circle", title: nil,
                   text: AppLocalized("Copies the last 50 commits of the default branch. Public repositories only for now."))
        case .running(let state):
            progress(state)
        case .failed(let failure):
            notice(symbol: failure.symbol, title: failure.title, text: failureText(failure))
                .accessibilityIdentifier(failure.accessibilityID)
        }
    }

    private func notice(symbol: String, title: String?, text: String) -> some View {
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

    private func progress(_ state: CodeCloneState) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: Self.progressLine(state))
                    .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                    .monospacedDigit()
                SenkoProgressBar(value: Self.fraction(state))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("code.clone.progress")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    stepRow(step, index: index, current: Self.stepIndex(state.phase))
                }
            }
        }
    }

    private func stepRow(_ step: (phase: CodeClonePhase, title: String, done: String), index: Int, current: Int) -> some View {
        let done = index < current
        let now = index == current
        return HStack(spacing: 12) {
            ZStack {
                Circle().strokeBorder(done || now ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.strong)
                if done { Image(systemName: "checkmark").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.ember) }
            }
            .frame(width: 22, height: 22).accessibilityHidden(true)
            Text(verbatim: done ? step.done : step.title)
                .senkoType(.body, emphasis: now)
                .foregroundStyle(done || now ? SenkoColor.ink : SenkoColor.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(now ? .isSelected : [])
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        switch phase {
        case .running:
            Button { cancel() } label: { Label("Cancel clone", systemImage: "xmark").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("code.clone.cancel")
        case .failed(let failure) where mode == .github && failure != .cancelled && chosen != nil:
            Button { if let chosen { startGitHub(chosen) } } label: {
                Label("Try again", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .accessibilityIdentifier("code.clone.retry")
        case _ where mode == .github:
            Button { switchMode(.url) } label: { Label("Clone from URL", systemImage: "link").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("code.clone.fromURL")
        case .failed(let failure) where failure != .cancelled:
            Button { start() } label: { Label("Try again", systemImage: "arrow.clockwise").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary))
                .disabled(!ready)
                .accessibilityIdentifier("code.clone.retry")
        default:
            Button { start() } label: { Label("Clone", systemImage: "arrow.down.circle").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary))
                .disabled(!ready)
                .accessibilityIdentifier("code.clone.start")
        }
    }

    private var ready: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty && (try? CodeStore.checkName(name)) != nil
    }

    // MARK: Actions

    private func start() {
        guard ready, !running else { return }
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = name
        follow(project) { await clone(address, project) }
    }

    /// Runs a clone the sheet started, showing its states, and opens the project when it's done.
    private func follow(_ project: String, _ start: @escaping () async -> AsyncThrowingStream<CodeCloneState, Error>) {
        phase = .running(CodeCloneState(phase: .connecting))
        task = Task {
            do {
                for try await state in await start() {
                    if Task.isCancelled { return }
                    phase = .running(state)
                }
                guard !Task.isCancelled else { return }
                dismiss()
                onCloned(project)
            } catch is CancellationError {
                // Cancel clone already set the phase.
            } catch let failure as CodeFailure {
                guard !Task.isCancelled else { return }
                phase = .failed(Self.cloneFailure(failure))
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(.io)
            }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        phase = .failed(.cancelled)
    }

    private func close() {
        if running { task?.cancel() }
        dismiss()
    }

    // MARK: Rules

    /// The clone failure a coordinator error stands for; anything without its own case reads as a write failure.
    nonisolated static func cloneFailure(_ failure: CodeFailure) -> CodeCloneFailure {
        switch failure {
        case .clone(let kind): kind
        case .nameTaken: .nameTaken
        default: .io
        }
    }

    /// A project name from the address: its last path segment without `.git` (and without a leading dot), made free in
    /// the library with " 2", " 3"… Empty when the address has no usable segment.
    nonisolated static func suggestedName(for address: String, taken: Set<String>) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = URLComponents(string: trimmed)?.path ?? trimmed
        guard var base = path.split(separator: "/").last.map(String.init) else { return "" }
        base = base.removingPercentEncoding ?? base   // percent-escapes only: "+" stays "+"
        if base.lowercased().hasSuffix(".git") { base = String(base.dropLast(4)) }
        return freeName(base, taken: taken)
    }

    /// `base` without leading dots or outer spaces, made free among `taken` with " 2", " 3"…; empty when it is no
    /// project name. Android twin: `freeName` in code/ui/CodeLibraryScreen.kt (the same rule).
    nonisolated static func freeName(_ base: String, taken: Set<String>) -> String {
        var name = base
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (try? CodeStore.checkName(name)) != nil else { return "" }
        guard taken.contains(name) else { return name }
        var number = 2
        while taken.contains("\(name) \(number)") { number += 1 }
        return "\(name) \(number)"
    }

    private static let steps: [(phase: CodeClonePhase, title: String, done: String)] = [
        (.connecting, AppLocalized("Connecting"), AppLocalized("Connected")),
        (.receiving, AppLocalized("Receiving objects"), AppLocalized("Received objects")),
        (.resolving, AppLocalized("Resolving changes"), AppLocalized("Resolved changes")),
        (.checkingOut, AppLocalized("Checking out files"), AppLocalized("Checked out files")),
    ]

    private static func stepIndex(_ phase: CodeClonePhase) -> Int {
        switch phase {
        case .connecting: 0
        case .receiving: 1
        case .resolving: 2
        case .checkingOut: 3
        case .done, .failed: 4
        }
    }

    private static func fraction(_ state: CodeCloneState) -> Double {
        switch state.phase {
        case .connecting: 0
        case .receiving: state.totalObjects > 0 ? min(1, Double(state.objects) / Double(state.totalObjects)) : 0
        case .resolving, .checkingOut, .done, .failed: 1
        }
    }

    private static func progressLine(_ state: CodeCloneState) -> String {
        switch state.phase {
        case .connecting: return AppLocalized("Connecting…")
        case .receiving:
            let size = ByteCountFormatter.string(fromByteCount: Int64(clamping: state.receivedBytes), countStyle: .file)
            guard state.totalObjects > 0 else { return AppLocalized("Receiving objects · \(size)") }
            let objects = state.objects.formatted(), total = state.totalObjects.formatted()
            return AppLocalized("Receiving objects · \(objects) of \(total) · \(size)")
        case .resolving: return AppLocalized("Resolving changes")
        case .checkingOut, .done, .failed: return AppLocalized("Checking out files")
        }
    }
}
