import SwiftUI

/// Settings › Backup & restore. Both tabs stay alive while hidden, so a picked
/// package or a category selection survives switching between them.
struct BackupAndRestoreView: View {
    enum Tab: Hashable {
        case backup
        case restore
    }

    @State private var tab: Tab
    @State private var openedInitialPackage = false
    @StateObject private var restoreSession: RestoreSession
    private let initialPackageURL: URL?

    init(initialTab: Tab = .backup, initialPackageURL: URL? = nil) {
        _tab = State(initialValue: initialPackageURL == nil ? initialTab : .restore)
        _restoreSession = StateObject(wrappedValue: RestoreSession())
        self.initialPackageURL = initialPackageURL
    }

    /// For tests and previews: drive the Restore tab with a prepared session.
    init(initialTab: Tab, session: RestoreSession) {
        _tab = State(initialValue: initialTab)
        _restoreSession = StateObject(wrappedValue: session)
        initialPackageURL = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) {
                Text("Backup").tag(Tab.backup)
                Text("Restore").tag(Tab.restore)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            ZStack {
                pane(.backup) { BackupTabView() }
                pane(.restore) { RestoreTabView(session: restoreSession) }
            }
        }
        .background(SenkoColor.paper)
        .navigationTitle("Backup & Restore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .onAppear {
            guard !openedInitialPackage, let initialPackageURL else { return }
            openedInitialPackage = true
            restoreSession.open(initialPackageURL)
        }
    }

    /// A tab that keeps its state when hidden but takes no touches and is
    /// invisible to VoiceOver.
    private func pane<Content: View>(_ which: Tab, @ViewBuilder content: () -> Content) -> some View {
        content()
            .opacity(tab == which ? 1 : 0)
            .allowsHitTesting(tab == which)
            .accessibilityHidden(tab != which)
    }
}
