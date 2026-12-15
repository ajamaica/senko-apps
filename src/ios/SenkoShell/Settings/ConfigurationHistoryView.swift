import SwiftUI

struct ConfigAuditView: View {
    @ObservedObject private var log = ConfigAuditLog.shared
    @ObservedObject var reverts: AuditRevertState
    @State private var entries: [ConfigAuditEntry] = []
    @State private var usage = (count: 0,capacity: 0)
    @State private var candidate: ConfigAuditEntry?
    @State private var clearConfirmation = false

    var body: some View {
        List {
            Section {
                Text("Review changes to Senko’s configuration.").foregroundStyle(SenkoColor.secondary)
                HStack {
                    Text("\(usage.count) / \(usage.capacity)").monospacedDigit()
                    Spacer()
                    Button(role: .destructive) { clearConfirmation = true } label: {
                        Label("Clear all",systemImage: "trash").foregroundStyle(SenkoColor.error)
                    }.frame(minHeight: 48)
                }
                if usage.count > entries.count { Text("Showing the latest 200 changes.").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            }.listRowBackground(SenkoColor.surface)
            if entries.isEmpty { Text("No settings changes yet.").foregroundStyle(SenkoColor.secondary).listRowBackground(SenkoColor.surface) }
            ForEach(entries) { entry in row(entry).listRowBackground(SenkoColor.surface) }
        }
        .senkoSettingsChrome()
        .onAppear(perform: reload)
        .onChange(of: log.revision) { _ in reload() }
        .confirmationDialog("Revert this change?",isPresented: Binding(get: { candidate != nil },set: { if !$0 { candidate = nil } }),titleVisibility: .visible,presenting: candidate) { entry in
            Button("Revert",role: .destructive) { reverts.confirm(id: entry.id);candidate = nil }
            Button("Cancel",role: .cancel) { candidate = nil }
        } message: { entry in
            Text(verbatim: "\(entry.key)\n\(auditDisplayJSON(entry.newValueJSON)) → \(auditDisplayJSON(entry.oldValueJSON))")
        }
        .confirmationDialog("Clear configuration history?",isPresented: $clearConfirmation,titleVisibility: .visible) {
            Button("Clear all",role: .destructive) { log.clearAll();reload() }
        }
        .alert(item: Binding(get: { reverts.result },set: { if $0 == nil { reverts.acknowledge() } })) { result in
            Alert(title: Text(result.outcome.ok ? "Reverted" : "Could not revert"),
                  message: Text(result.outcome.reason ?? ""),dismissButton: .cancel(Text("OK")))
        }
    }
    private func reload() { entries = log.recent(limit: 200);usage = log.usage() }
    private func row(_ entry: ConfigAuditEntry) -> some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Text(status(entry.status)).senkoType(.caption, emphasis: true)
                    .padding(.horizontal,8).padding(.vertical,4).background(SenkoColor.raised,in: Capsule())
                Text(actor(entry.actor)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Spacer()
                TimelineView(.periodic(from: .now,by: 60)) { context in
                    age(entry.at,now: context.date).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
            Text(entry.key).senkoType(.headline, plain: true).monospaced().textSelection(.enabled)
            Text(verbatim: "\(auditDisplayJSON(entry.oldValueJSON)) → \(auditDisplayJSON(entry.newValueJSON))")
                .senkoType(.caption).textSelection(.enabled)
            if let caption = entry.caption,!caption.isEmpty { Text(caption).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            if entry.status == .applied {
                Button { candidate = entry } label: { Label("Revert",systemImage: "arrow.uturn.backward") }.disabled(reverts.pending.contains(entry.id)).frame(minHeight: 48)
            } else if entry.status == .reverted { Text("Reverted").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
        }.padding(.vertical,6)
    }
    private func status(_ status: ConfigAuditStatus) -> LocalizedStringKey {
        switch status { case .applied: "Applied";case .rejected: "Rejected";case .timeout: "Timed out";case .reverted: "Reverted" }
    }
    private func actor(_ actor: ConfigAuditActor) -> LocalizedStringKey {
        switch actor { case .agent: "Agent";case .user: "You";case .agentRevert: "Agent revert";case .userRevert: "Your revert" }
    }
    @ViewBuilder private func age(_ date: Date,now: Date) -> some View {
        switch auditAge(date,now: now,calendar: .current) {
        case .now: Text("Just now")
        case .minutes(let count): Text("\(count) min ago")
        case .hours(let count): Text("\(count) hr ago")
        case .yesterday: Text("Yesterday")
        case .date: Text(date,format: .dateTime.day().month().year())
        }
    }
}
