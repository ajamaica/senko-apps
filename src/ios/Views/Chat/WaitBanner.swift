import SwiftUI

/// The chat's senko-wait waits: a Style banner ("Waiting · resumes 3:40 PM") that opens the list of waits, each with
/// its Cancel.
struct ChatWaits: View {
    private let sessionId: String
    @ObservedObject private var scheduler: WaitScheduler
    @State private var expanded = false

    init(sessionId: String, scheduler: WaitScheduler? = nil) {
        self.sessionId = sessionId
        self.scheduler = scheduler ?? .shared
    }

    private var mine: [Wait] { scheduler.waits.filter { $0.sessionId == sessionId }.sorted { $0.nextAt < $1.nextAt } }

    private func line(_ w: Wait) -> String {
        let next = Date(timeIntervalSince1970: TimeInterval(w.nextAt)).formatted(date: .omitted, time: .shortened)
        if w.kind == .wait { return String(format: AppLocalized("Waiting · resumes %@"), next) }
        let until = Date(timeIntervalSince1970: TimeInterval(w.deadline ?? w.nextAt)).formatted(date: .abbreviated, time: .shortened)
        return String(format: AppLocalized("Watching · next check %@ · until %@"), next, until)
    }

    var body: some View {
        if let first = mine.first {
            // No spacing: a closed reveal would still be given its gap.
            VStack(alignment: .leading, spacing: SenkoSpace.s0) {
                Button { expanded.toggle() } label: {
                    SenkoBanner(text: Text(verbatim: line(first)), symbol: first.kind == .wait ? "hourglass" : "eye") {
                        SenkoDisclosureChevron(isOpen: expanded, size: SenkoIconSize.small)
                            .frame(minHeight: SenkoControl.hitArea)
                            .padding(.trailing, SenkoSpace.s10)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? AppLocalized("Expanded") : AppLocalized("Collapsed"))
                .accessibilityHint(AppLocalized("Shows what this chat is waiting for"))
                SenkoReveal(isOpen: expanded) {
                    VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                        ForEach(mine) { w in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading) {
                                    Text(w.note).senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                                    Text(line(w)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                }
                                Spacer()
                                Button { _ = scheduler.cancel(sessionId: sessionId, id: w.id) } label: {
                                    Label(AppLocalized("Cancel"), systemImage: "xmark")
                                }
                                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                                .fixedSize()
                            }
                        }
                        if mine.count > 1 {
                            Button { _ = scheduler.cancel(sessionId: sessionId, id: nil) } label: {
                                Label(AppLocalized("Cancel all"), systemImage: "xmark.circle")
                            }
                            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                            .fixedSize()
                        }
                    }
                    .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
                }
            }
        }
    }
}
