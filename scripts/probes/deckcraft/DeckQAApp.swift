import SwiftUI

/// Dedicated QA bundle, using the production editor and worker unchanged.
@main struct DeckQAApp: App {
    @State private var report: String?
    @State private var proofVisible = true
    var body: some Scene { WindowGroup {
        DeckScreen().overlay(alignment:.bottomLeading) {
            if proofVisible {Button("Run worker proof") {runProof()}.buttonStyle(.borderedProminent).padding(16)}
        }.onOpenURL {url in if url.scheme=="deckqa" && url.host=="worker-proof" {runProof()}
        }.sheet(isPresented:Binding(get:{report != nil},set:{if !$0 {report=nil}})) {Text(report ?? "").padding(24)}
    } }
    @MainActor private func runProof() {
        Task {
            do { _ = try await DeckWorkerProof.run();proofVisible=false;report="Worker proof passed: project isolation, stale assistant rejection, shared undo and redo, PPTX/native/PDF export, PDF notes." }
            catch {report="Worker proof failed: " + error.localizedDescription}
        }
    }

}
