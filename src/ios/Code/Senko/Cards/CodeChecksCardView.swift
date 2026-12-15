import SwiftUI

/// A branch's checks, each with its status symbol. With a GitHub repository on the card and the project open, the
/// checks are live (`CodeChecksModel`, polled while the card shows) and each failed one has Fix this (the ember Senko
/// mark), which puts the check on the panel's chip and asks Senko to fix it (`CodeEditorHost.fixCheck`). Otherwise the
/// checks the card was made with, and Fix this off. Check names are GitHub's: plain text, hidden characters escaped.
/// Android twin: code/senko/cards/CodeChecksCard.kt.
struct CodeChecksCardView: View {
    let card: CodeChecksCard
    /// The card's live checks; nil draws `card.checks`.
    var live: CodeChecksModel? = nil
    /// Fix this for a failed run; nil leaves it off.
    var fix: ((GitHubCheckRun) async -> Void)? = nil
    /// The tool row the card is drawn in: measured again when the live checks change the card's height.
    var rowID: String? = nil

    /// One drawn check: its name, "passed", "failed", "running" or "pending", and the run it is (live only).
    struct Row: Equatable {
        let name: String
        let status: String
        var run: GitHubCheckRun? = nil
    }

    var body: some View {
        if let live, let target = card.ownerAndRepo {
            CodeLiveChecksView(card: card, owner: target.owner, repo: target.repo, model: live, fix: fix, rowID: rowID)
        } else {
            CodeChecksBody(branch: card.branch, rows: card.checks.map { Row(name: $0.name, status: $0.status) },
                           summary: nil, fix: nil, fixing: nil) { EmptyView() }
        }
    }

    /// The rows GitHub's runs draw as.
    static func rows(_ runs: [GitHubCheckRun]) -> [Row] {
        runs.map { run in
            let status = run.isFailure ? "failed"
                : run.isCompleted ? "passed"
                : run.status == "in_progress" ? "running" : "pending"
            return Row(name: run.name, status: status, run: run)
        }
    }

    static func symbol(_ status: String) -> String {
        switch status {
        case "passed": "checkmark.circle.fill"
        case "failed": "xmark.circle.fill"
        default: "clock"
        }
    }

    static func tint(_ status: String) -> Color {
        status == "failed" ? CodeDiffColors.removedText : status == "passed" ? CodeDiffColors.addedText : SenkoColor.secondary
    }

    static func statusName(_ status: String) -> String {
        switch status {
        case "passed": AppLocalized("Passed (check)")
        case "failed": AppLocalized("Failed (check)")
        case "running": AppLocalized("Running (check)")
        default: AppLocalized("Waiting (check)")
        }
    }

    /// The line under the checks: how they stand, or why they stopped updating.
    static func summaryLine(_ summary: ChecksSummary, failure: GitHubFailure?, empty: Bool) -> String {
        if let failure { return AppLocalized("Checks stopped updating. \(CodeGitHub.message(failure))") }
        switch summary {
        case .pending: return empty ? AppLocalized("Waiting for checks to start") : AppLocalized("Checks running")
        case .passed: return AppLocalized("All checks passed")
        case .failed(let count): return AppLocalized("\(count) checks failed")
        }
    }
}

/// The live card: polls while it shows, Fix this on each failed run.
private struct CodeLiveChecksView: View {
    let card: CodeChecksCard
    let owner: String
    let repo: String
    @ObservedObject var model: CodeChecksModel
    let fix: ((GitHubCheckRun) async -> Void)?
    let rowID: String?
    @State private var fixing: Int64?

    var body: some View {
        CodeChecksBody(branch: card.branch, rows: CodeChecksCardView.rows(model.runs),
                       summary: CodeChecksCardView.summaryLine(model.summary, failure: model.failure, empty: model.runs.isEmpty),
                       fix: fix.map { fix in { run in
                           guard fixing == nil else { return }
                           fixing = run.id
                           Task { await fix(run); fixing = nil }
                       } },
                       fixing: fixing) { EmptyView() }
            .onAppear { if !model.isPolling { model.start(owner: owner, repo: repo, ref: card.branch) } }
            .onDisappear { model.stop() }
            .codeCardResizes(rowID ?? "", on: LiveChecksShape(rows: CodeChecksCardView.rows(model.runs).map(\.status), failure: model.failure,
                                                    fixing: fixing))
    }
}

/// What changes the live card's height.
private struct LiveChecksShape: Equatable {
    let rows: [String]
    let failure: GitHubFailure?
    let fixing: Int64?
}

private struct CodeChecksBody<Footer: View>: View {
    let branch: String
    let rows: [CodeChecksCardView.Row]
    let summary: String?
    let fix: ((GitHubCheckRun) -> Void)?
    let fixing: Int64?
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                Text(verbatim: AppLocalized("Checks on \(CodeVisibleText.plain(branch))"))
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: CodeChecksCardView.symbol(row.status)).foregroundStyle(CodeChecksCardView.tint(row.status))
                            .accessibilityHidden(true)
                        Text(verbatim: CodeVisibleText.plain(row.name)).foregroundStyle(SenkoColor.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(verbatim: CodeChecksCardView.statusName(row.status)).foregroundStyle(SenkoColor.secondary)
                    }
                    .senkoType(.footnote)
                    .accessibilityElement(children: .combine)
                    if let fix, let run = row.run, row.status == "failed" {
                        CodeCardFlow {
                            CodeCardButton(action: .checksFix, primary: true) { fix(run) }
                                .disabled(fixing != nil)
                        }
                    }
                }
            }
            if fix == nil, summary == nil {
                CodeCardFlow { CodeCardButton(action: .checksFix) {}.disabled(true) }
            }
            if let summary {
                Text(verbatim: summary)
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("code.card.checks.summary")
            }
            footer()
        }
        .codeCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.checks")
    }
}
