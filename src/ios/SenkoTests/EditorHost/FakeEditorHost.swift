import Foundation
@testable import Senko

/// Scripted `ChatEditorHost` that records what the chat engine asks of it.
@MainActor
final class FakeEditorHost: ChatEditorHost {
    var documentRef: DocumentRef
    var tools: [AgentToolDefinition] = []
    var promptSection: String = ""
    var note: String = ""
    var result = EditorHostToolResult(text: "ok", success: true, imagePNG: nil)

    private(set) var handled: [(name: String, args: String)] = []
    private(set) var begins = 0
    private(set) var ends: [EditorMessageOutcome] = []

    init(documentRef: DocumentRef = DocumentRef(kind: "slides", id: "A1", name: "Q3")) {
        self.documentRef = documentRef
    }

    func contextNote() async -> String { note }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        handled.append((name, argumentsJSON))
        return result
    }

    func beginMessage() { begins += 1 }
    func endMessage(_ outcome: EditorMessageOutcome) { ends.append(outcome) }
}
