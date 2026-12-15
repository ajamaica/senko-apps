import Foundation

extension Notification.Name {
    /// A document chat asked for a spreadsheet with Ask Senko's panel (`object`: the file's URL). An editor already
    /// showing that file opens its panel.
    static let senkoSheetsOpenAsk = Notification.Name("senkoSheetsOpenAsk")
}

/// Sheets in the chat list (phase 3 plan, "Chat-list routing"): a chat that belongs to a spreadsheet lists `senko_sheets`
/// while the file is closed, and a tap on it opens the file in Sheets with the Ask Senko panel. Registered at app start.
@MainActor
enum SheetsEditorDocuments {
    static let kind = "sheets"

    /// Files whose editor should open with the panel, by `SheetsCommand.key`: the editor takes its request when it opens
    /// (or at once, when it is already open).
    private static var pendingAsk: Set<String> = []

    static func register() {
        EditorDocumentCatalog.register(kind: kind, stubTools: [SheetsAsk.tool]) { open($0) }
    }

    /// Shows the spreadsheet `ref` names, with the panel open. The file is found by its id (SheetsDocumentID) in the
    /// Office documents folder, so a rename keeps working. False when no spreadsheet there has that id any more (the row
    /// then opens as a plain chat).
    /// `show` (tests) stands in for asking this window's Office presenter for the file.
    static func open(_ ref: DocumentRef, in folder: URL? = nil, show: ((URL) -> Void)? = nil) -> Bool {
        let folder = folder ?? OfficeEnvironment.documentsURL
        guard ref.kind == kind, let id = UUID(uuidString: ref.id), let url = SheetsDocumentID.url(for: id, in: folder) else {
            return false
        }
        pendingAsk.insert(SheetsCommand.key(url))
        NotificationCenter.default.post(name: .senkoSheetsOpenAsk, object: url)
        if let show { show(url) } else { DeepLinkCoordinator.shared.requestDocument(url) }
        return true
    }

    /// The editor showing `url` takes the panel request a document chat left for it: true once.
    static func takeAskRequest(for url: URL) -> Bool {
        pendingAsk.remove(SheetsCommand.key(url)) != nil
    }
}

/// Where the Sheets panel's chat comes from: the spreadsheet's own chat (ViewModelCache); in DEBUG with
/// `-sheetsAskFake YES` (UI tests, screenshots), a scripted chat model; with `NOMODEL`, a chat with no model set up.
@MainActor
enum SheetsAskLaunch {
    /// The panel's chat for `ref`: the scripted one, or nil to leave EditorChatSession's own default.
    static func loadVM() -> ((DocumentRef) async -> AIChatViewModel)? {
        #if DEBUG
        if let mode = fakeMode, mode == "YES" || mode == "NOMODEL" {
            return ScriptedEditorChatProvider.loadVM(mode: mode, app: "sheets", displayName: "Sheets") { ScriptedEditorTurns.sheets($0) }
        }
        #endif
        return nil
    }

    #if DEBUG
    /// `-sheetsAskFake YES|NOMODEL`.
    static var fakeMode: String? { ScriptedEditorChatProvider.launchValue("-sheetsAskFake") }
    #endif
}

#if DEBUG
extension ScriptedEditorTurns {
    /// Sheets' UI-test answer, as the old Sheets UI-test runner gave it: a new message reads the sheet
    /// (`outline`, so the edit goes out at the revision Senko last saw, as the prompt asks), then writes "Senko" in the
    /// selection's first cell (from the context note's "Sheet1 · B2" line), then says "I wrote Senko in the selected cell."
    static func sheets(_ messages: [AgentMessage]) -> [AgentStreamEvent] {
        guard let result = resultIDs(messages).first else { return call(SheetsAsk.toolName, ["action": "outline"], idPrefix: "sheets-read-") }
        if result.hasPrefix("sheets-read-") {
            let (sheet, cell) = sheetsPosition(messages)
            let commands = "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"\(cell)\",\"input\":\"Senko\",\"sheet\":\"\(sheet)\"}}]"
            return call(SheetsAsk.toolName, ["action": "edit", "commands": commands], idPrefix: "sheets-edit-")
        }
        return say(["I wrote ", "Senko in the selected cell."])
    }

    /// The sheet and first cell the latest context note names ("Sheet1 · B2:C9" → Sheet1, B2); Sheet1, A1 without one.
    static func sheetsPosition(_ messages: [AgentMessage]) -> (sheet: String, cell: String) {
        let line = latestNote(messages)?.split(separator: "\n").first { $0.contains(" · ") && !$0.hasPrefix("Selected: ") }
        guard let line, let split = line.range(of: " · ") else { return ("Sheet1", "A1") }
        let range = line[split.upperBound...]
        return (String(line[..<split.lowerBound]), String(range.prefix { $0 != ":" }))
    }
}
#endif
