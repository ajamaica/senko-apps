import Foundation

extension Notification.Name {
    /// A document chat asked for a Word document with Ask Senko's panel (`object`: the file's URL). An editor already
    /// showing that file opens its panel.
    static let senkoDocsOpenAsk = Notification.Name("senkoDocsOpenAsk")
}

/// Docs in the chat list (phase 5 plan, Decisions "Chat-list routing"): a chat that belongs to a document lists
/// `senko_docs_edit` while the file is closed, and a tap on it opens the file in Docs with the Ask Senko panel.
/// Registered at app start. Android twin: office/docs/ask/DocsEditorDocuments.kt.
@MainActor
enum DocsEditorDocuments {
    static let kind = "docs"

    /// Files whose editor should open with the panel, by `OfficeDocumentID.key`: the editor takes its request when it
    /// opens (or at once, when it is already open).
    private static var pendingAsk: Set<String> = []

    static func register() {
        EditorDocumentCatalog.register(kind: kind, stubTools: [DocsAsk.tool]) { open($0) }
    }

    /// Shows the document `ref` names, with the panel open. The file is found by its id (DocsDocumentID) in the Office
    /// documents folder, so a rename keeps working. False when no document there has that id any more (the row then
    /// opens as a plain chat). `show` (tests) stands in for asking this window's Office presenter for the file.
    static func open(_ ref: DocumentRef, in folder: URL? = nil, show: ((URL) -> Void)? = nil) -> Bool {
        let folder = folder ?? OfficeEnvironment.documentsURL
        guard ref.kind == kind, let id = UUID(uuidString: ref.id), let url = DocsDocumentID.url(for: id, in: folder) else {
            return false
        }
        pendingAsk.insert(OfficeDocumentID.key(url))
        NotificationCenter.default.post(name: .senkoDocsOpenAsk, object: url)
        if let show { show(url) } else { DeepLinkCoordinator.shared.requestDocument(url) }
        return true
    }

    /// The editor showing `url` takes the panel request a document chat left for it: true once.
    static func takeAskRequest(for url: URL) -> Bool {
        pendingAsk.remove(OfficeDocumentID.key(url)) != nil
    }
}

/// Where the Docs panel's chat comes from: the document's own chat (ViewModelCache); in DEBUG with `-docsAskFake YES`
/// (UI tests, screenshots), a scripted chat model; with `NOMODEL`, a chat with no model set up.
@MainActor
enum DocsAskLaunch {
    /// The panel's chat for `ref`: the scripted one, or nil to leave EditorChatSession's own default.
    static func loadVM() -> ((DocumentRef) async -> AIChatViewModel)? {
        #if DEBUG
        if let mode = fakeMode, mode == "YES" || mode == "NOMODEL" {
            return ScriptedEditorChatProvider.loadVM(mode: mode, app: "docs", displayName: "Docs") { ScriptedEditorTurns.docs($0) }
        }
        #endif
        return nil
    }

    #if DEBUG
    /// `-docsAskFake YES|NOMODEL`.
    static var fakeMode: String? { ScriptedEditorChatProvider.launchValue("-docsAskFake") }
    #endif
}

#if DEBUG
extension ScriptedEditorTurns {
    /// Docs' UI-test answer (in place of Draft's fake runner): a new message reads the outline, then edits: with the
    /// selection chip on (the context note's "Selected: … blocks ID…" line) it rewrites the chip's first block as
    /// "Rewritten by Senko", else it adds "Next steps from Senko" after the last block; then a reply streamed slowly
    /// enough (about 6 s) for a UI test to try typing while Senko still holds the document.
    static func docs(_ messages: [AgentMessage]) -> [AgentStreamEvent] {
        guard let result = resultIDs(messages).first else { return call(DocsAsk.toolName, ["action": "outline"], idPrefix: "docs-read-") }
        if result.hasPrefix("docs-read-") {
            let op: [String: Any]
            if let chip = docsChipBlock(messages) {
                op = ["op": "replace", "id": chip, "markdown": "Rewritten by Senko"]
            } else {
                op = ["op": "insert_after", "id": docsLastBlock(messages) ?? "start", "markdown": "Next steps from Senko"]
            }
            let ops = (try? JSONSerialization.data(withJSONObject: [op], options: [.sortedKeys]))
                .map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            return call(DocsAsk.toolName, ["action": "edit", "ops": ops], idPrefix: "docs-edit-")
        }
        let reply = "I changed the document as you asked. Have a look at the page, and tap Undo in this panel if you want it back the way it was."
        return say(reply.split(separator: " ").map { "\($0) " })
    }

    /// The chip's first block id from the latest context note's "Selected: …, blocks A, B: …" line.
    static func docsChipBlock(_ messages: [AgentMessage]) -> String? {
        guard let line = latestNote(messages)?.split(separator: "\n").first(where: { $0.hasPrefix("Selected: ") }),
              let start = line.range(of: ", blocks ") else { return nil }
        let ids = line[start.upperBound...].prefix { $0 != ":" }
        let first = ids.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        return first?.isEmpty == false ? first : nil
    }

    /// The last block id of the newest outline result.
    static func docsLastBlock(_ messages: [AgentMessage]) -> String? {
        let content = newestTurn(messages)?.parts.compactMap { part -> String? in
            if case .toolResult(_, _, let content, _, _, _, _, _) = part { return content } else { return nil }
        }.first
        guard let data = content?.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = object["blocks"] as? [[String: Any]] else { return nil }
        return blocks.last?["id"] as? String
    }
}
#endif
