import SwiftUI

struct LogManagementView: View {
    @StateObject private var inventory = LogManagementViewModel()
    @StateObject private var reverts = AuditRevertState()
    @ObservedObject private var logging = LoggingManager.shared
    @State private var tab: String
    @State private var confirmDelete = false
    init(initialTab: String = "logs") { _tab = State(initialValue: diagnosticsTab(initialTab)) }
    var body: some View {
        VStack(spacing: 0) {
            Picker("Logs",selection: $tab) {
                Text("Logs").tag("logs")
                Text("Config changes").tag("config-audit")
            }.pickerStyle(.segmented).padding()
            if tab == "config-audit" { ConfigAuditView(reverts: reverts) }
            else { logs }
        }.background(SenkoColor.paper).senkoSettingsChrome().navigationTitle("Logs")
    }
    private var logs: some View {
        List {
            Section { Toggle(isOn: $logging.isEnabled) { SenkoSettingsRowLabel(title: "Enable logging",symbol: "doc.text") } }.listRowBackground(SenkoColor.surface)
            if inventory.loading && inventory.logFiles.isEmpty { SenkoSpinner().frame(maxWidth: .infinity).listRowBackground(SenkoColor.surface) }
            if !inventory.loading && inventory.logFiles.isEmpty { Text("No log files").foregroundStyle(SenkoColor.secondary).listRowBackground(SenkoColor.surface) }
            logSection("Logs",files: inventory.runningFiles)
            logSection("Crash reports",files: inventory.crashFiles)
            if !inventory.logFiles.isEmpty {
                Section {
                    HStack { SenkoSettingsRowLabel(title: "Total",symbol: "externaldrive");Spacer();Text(inventory.format(inventory.totalSize)).foregroundStyle(SenkoColor.secondary) }
                    ShareLink(items: inventory.logFiles.map(\.url)) { SenkoSettingsRowLabel(title: "Share all",symbol: "square.and.arrow.up") }
                    Button(role: .destructive) { confirmDelete = true } label: { SenkoSettingsRowLabel(title: "Delete all",symbol: "trash",color: SenkoColor.error) }
                }.listRowBackground(SenkoColor.surface)
            }
        }.task { await inventory.load() }
            .refreshable { await inventory.load() }
            .confirmationDialog("Delete all logs?",isPresented: $confirmDelete,titleVisibility: .visible) {
                Button("Delete all",role: .destructive) { Task { await inventory.deleteAll() } }
            } message: { Text(inventory.format(inventory.totalSize)) }
    }
    @ViewBuilder private func logSection(_ title: LocalizedStringKey,files: [LogManagementViewModel.LogFile]) -> some View {
        if !files.isEmpty {
            Section(title) {
                ForEach(files,id: \.url) { file in
                    NavigationLink {
                        LogDetailView(url: file.url,name: file.name)
                    } label: {
                        VStack(alignment: .leading,spacing: 5) {
                            Text(file.name).senkoType(.body, emphasis: true).lineLimit(2)
                            HStack { Text(file.date,format: .dateTime);Spacer();Text(inventory.format(file.size)) }
                                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }.frame(minHeight: 48)
                    }
                }.onDelete { indexes in
                    let urls = indexes.map { files[$0].url }
                    Task { await inventory.delete(urls) }
                }
            }.listRowBackground(SenkoColor.surface)
        }
    }
}

struct LogDetailView: View {
    let url: URL
    let name: String
    @State private var content = ""
    @State private var loading = true
    var body: some View {
        Group {
            if loading { SenkoSpinner().frame(maxWidth: .infinity,maxHeight: .infinity) }
            else { DiagnosticsText(text: content) }
        }.background(SenkoColor.paper).navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) } }
            .task(id: url) {
                loading = true
                let target = url
                let text = await Task.detached(priority: .userInitiated) { LoggingManager.shared.readLog(at: target) }.value
                guard !Task.isCancelled else { return }
                content = text;loading = false
            }
    }
}

private struct DiagnosticsText: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false;view.isSelectable = true
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = UIColor(SenkoColor.paper)
        view.textColor = UIColor(SenkoColor.ink)
        view.textContainerInset = .init(top: 16,left: 12,bottom: 16,right: 12)
        return view
    }
    func updateUIView(_ view: UITextView,context: Context) {
        // style: exception (Markdown and code: a log file's text keeps a fixed-width face)
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15,weight: .regular))
        if view.text != text { view.text = text }
    }
}
