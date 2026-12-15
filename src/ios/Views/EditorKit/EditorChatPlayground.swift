#if DEBUG
import SwiftUI

// The Ask Senko chat panel over a fake eight-line document, for trying the panel before a real editor hosts it.
//
//   -editorChatPlayground YES           show the playground instead of the app
//   -editorChatPlaygroundScripted YES   answer with PlaygroundScriptedProvider (no network, no account)
//   -editorChatPlaygroundDemo YES       pin "Line 3" and send two scripted prompts: a question, then an edit
//   -editorChatPlaygroundDetent half    the sheet's detent at start, and again after the demo (collapsed|half|full)
//   -editorChatPlaygroundSideRail NO    on iPhone Duo's outer display, model and ✕ in the sheet's header instead of the
//                                       side rail (how a plain iPhone looks; the 27.1 simulator runtime has only the Duo)
//   -editorChatPlaygroundPlacement fill the panel fills the screen (Code's Senko tab), with an empty state, no document
//
// A demo launch uses a new document id each time, so every run starts from an empty chat.

/// The playground's launch arguments (the `-key value` arguments land in UserDefaults' argument domain).
enum EditorChatPlaygroundLaunch {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "editorChatPlayground") }
    static var scripted: Bool { UserDefaults.standard.bool(forKey: "editorChatPlaygroundScripted") }
    static var demo: Bool { UserDefaults.standard.bool(forKey: "editorChatPlaygroundDemo") }
    /// The panel's `sideRail` override; nil (no argument) follows the window.
    static var sideRail: Bool? {
        UserDefaults.standard.object(forKey: "editorChatPlaygroundSideRail") == nil
            ? nil : UserDefaults.standard.bool(forKey: "editorChatPlaygroundSideRail")
    }
    /// `fill`: the panel over the whole screen (`EditorChatPanelPlacement.fill`), as Code's Senko tab shows it.
    static var fill: Bool { UserDefaults.standard.string(forKey: "editorChatPlaygroundPlacement") == "fill" }
    static var detent: EditorChatDetent? {
        switch UserDefaults.standard.string(forKey: "editorChatPlaygroundDetent") {
        case "collapsed": .collapsed
        case "half": .half
        case "full": .full
        default: nil
        }
    }
}

/// The fake document: eight numbered lines of a launch plan, and the shorter line the scripted model offers for each.
enum PlaygroundDocument {
    static let title = "Launch plan"
    static let lines = [
        "Launch plan for the Senko spring release",
        "Owner: the product team, with design and support",
        "The public launch is planned for the first week of March, once the beta has closed and everyone involved has reviewed the store listing.",
        "The beta opens to 500 testers on February 10",
        "Store screenshots ship in all 23 languages",
        "Support gets the new FAQ a week before launch",
        "The press note goes out on launch morning",
        "A retro follows two weeks after launch",
    ]
    static let rewrites = [
        "Senko spring release: launch plan",
        "Owner: product, with design and support",
        "Public launch: first week of March, after the beta and a listing review.",
        "Beta: 500 testers from February 10",
        "Screenshots in 23 languages",
        "Support FAQ: one week before launch",
        "Press note: launch morning",
        "Retro: two weeks after launch",
    ]
}

/// The playground's editor: the document's lines, the selected line, and the panel state it drives. Its one tool,
/// `senko_playground` `set_line {index, text}`, replaces a line (1-based) while `senkoEditing` shows, and offers Undo.
@MainActor
final class PlaygroundEditorHost: ObservableObject, ChatEditorHost {
    static let toolName = "senko_playground"

    let documentRef: DocumentRef
    let state: EditorPanelState
    @Published private(set) var lines = PlaygroundDocument.lines
    /// 1-based.
    @Published private(set) var selected = 3
    /// The line Senko last replaced and its text before, for Undo.
    private var undoLine: (index: Int, text: String)?
    /// How long a set_line holds `senkoEditing` on screen, so the panel's collapse can be seen.
    private let editDelay: UInt64

    init(documentRef: DocumentRef, editDelay: UInt64 = 700_000_000) {
        self.documentRef = documentRef
        self.editDelay = editDelay
        state = EditorPanelState()
        state.onRemoveChip = { [weak self] in self?.state.chip = nil }
        state.onUndo = { [weak self] in self?.undo() }
        select(3)
    }

    /// A tap on a line.
    func select(_ line: Int) {
        selected = line
        state.contextLine = "Line \(line) of \(lines.count)"
    }

    /// A long-press on a line: it becomes the chip the next message is about.
    func pin(_ line: Int) {
        select(line)
        state.chip = EditorPanelChip(label: "Line \(line)")
    }

    private func undo() {
        guard let undoLine else { return }
        lines[undoLine.index - 1] = undoLine.text
        self.undoLine = nil
        state.undo = .none
    }

    // MARK: ChatEditorHost

    var tools: [AgentToolDefinition] {
        [AgentToolDefinition(
            name: Self.toolName,
            description: "Edits the playground document. action set_line replaces line `index` (1-based) with `text`.",
            parameters: [
                "action": AgentToolParam(type: .string, description: "What to do.", enumValues: ["set_line"]),
                "index": AgentToolParam(type: .integer, description: "The line, 1 to \(lines.count)."),
                "text": AgentToolParam(type: .string, description: "The line's new text."),
            ],
            required: ["action", "index", "text"],
            propertyOrdering: ["action", "index", "text"]
        )]
    }

    var promptSection: String {
        "You are editing the playground document \"\(documentRef.name)\", \(lines.count) numbered lines, with the "
            + "\(Self.toolName) tool."
    }

    func contextNote() async -> String {
        let body = lines.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return "The user is on line \(selected) of \(lines.count).\n\(body)"
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        guard name == Self.toolName,
              let data = argumentsJSON.data(using: .utf8),
              let args = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              args["action"] as? String == "set_line",
              // The engine may pass the integer as a string ("3").
              let index = (args["index"] as? NSNumber)?.intValue ?? (args["index"] as? String).flatMap({ Int($0) }),
              lines.indices.contains(index - 1),
              let text = args["text"] as? String else {
            return EditorHostToolResult(text: "Use action set_line with index 1–\(lines.count) and text.",
                                        success: false, imagePNG: nil)
        }
        state.senkoEditing = true
        if editDelay > 0 { try? await Task.sleep(nanoseconds: editDelay) }
        undoLine = (index, lines[index - 1])
        lines[index - 1] = text
        state.undo = .available
        return EditorHostToolResult(text: "Line \(index) now reads: \(text)", success: true, imagePNG: nil)
    }

    func beginMessage() {
        // Only the latest Senko message offers Undo.
        undoLine = nil
        state.undo = .none
    }

    func endMessage(_ outcome: EditorMessageOutcome) {
        state.senkoEditing = false
    }
}

/// A model with no network: a question gets a line of text, a request to rewrite / shorten / change / edit / fix a line
/// gets a `senko_playground` call with that line's rewrite, and the tool's result gets a closing line. The line comes
/// from "Line N" in the message (the chip's "About:" line) or the editor's note, else line 3.
final class PlaygroundScriptedProvider: AgentProvider, @unchecked Sendable {
    let name = "Playground"
    let model: LLMModel
    var defaultMaxTokens: Int { 4096 }
    var sendsDataToThirdParty: Bool { false }
    /// Between streamed pieces, so the reply visibly streams.
    private let chunkDelay: UInt64

    init(model: LLMModel, chunkDelay: UInt64 = 60_000_000) {
        self.model = model
        self.chunkDelay = chunkDelay
    }

    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws
        -> AsyncThrowingStream<AgentStreamEvent, Error> {
        let events = Self.plan(messages: messages)
        let delay = chunkDelay
        return AsyncThrowingStream { continuation in
            let task = Task {
                for event in events {
                    if Task.isCancelled { break }
                    continuation.yield(event)
                    if delay > 0, case .textDelta = event { try? await Task.sleep(nanoseconds: delay) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The events answering `messages`.
    static func plan(messages: [AgentMessage]) -> [AgentStreamEvent] {
        // The newest user turn that isn't the editor's note-only message.
        let turn = messages.last { $0.role == .user && !EditorContextNote.isNoteOnly($0) }
        let results = turn?.parts.contains { if case .toolResult = $0 { return true } else { return false } } ?? false
        if results {
            let input = messages.reversed().lazy.compactMap { message -> [String: Any]? in
                for part in message.parts {
                    if case .toolUse(_, let name, let input) = part, name == PlaygroundEditorHost.toolName { return input }
                }
                return nil
            }.first
            let line = (input?["index"] as? NSNumber)?.intValue ?? 3
            return text("Done. Line \(line) is shorter now; ", "Undo puts it back.") + [.done(stopReason: .endTurn)]
        }
        let typed = turn?.parts.compactMap { part -> String? in
            guard case .text(let t) = part, !EditorContextNote.isNoteText(t) else { return nil }
            return t
        }.joined(separator: "\n") ?? ""
        let line = lineNumber(in: typed) ?? lineNumber(in: allText(turn)) ?? 3
        let lower = typed.lowercased()
        if ["rewrite", "shorter", "shorten", "change", "edit", "fix"].contains(where: lower.contains) {
            let rewrite = PlaygroundDocument.rewrites[line - 1]
            let args: [String: Any] = ["action": "set_line", "index": line, "text": rewrite]
            let json = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let id = "playground-\(UUID().uuidString.prefix(8))"
            return text("I'll tighten line \(line).")
                + [.contentBlockStart(.toolUse(id: id, name: PlaygroundEditorHost.toolName)),
                   .toolInputDelta(name: PlaygroundEditorHost.toolName, accumulated: json),
                   .toolCallComplete(id: id, name: PlaygroundEditorHost.toolName, args: args, metadata: nil),
                   .done(stopReason: .toolUse)]
        }
        return text("Line \(line) sets out ", "when and how this part of the launch happens. ",
                    "Ask me to rewrite it and I'll change it in the document.") + [.done(stopReason: .endTurn)]
    }

    private static func text(_ pieces: String...) -> [AgentStreamEvent] {
        [.contentBlockStart(.text)] + pieces.map { .textDelta($0) }
    }

    private static func allText(_ message: AgentMessage?) -> String {
        message?.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined(separator: "\n") ?? ""
    }

    /// The first "line N" (any case) with N in 1…8.
    private static func lineNumber(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "\\bline (\\d+)", options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text), let n = Int(text[r]),
               PlaygroundDocument.lines.indices.contains(n - 1) { return n }
        }
        return nil
    }
}

/// The scripted model the playground's chat runs on. It is set on the chat's view model only (`entryOverride`), never
/// added to the provider config: the default group, the provider file and sync stay as they are.
enum PlaygroundModel {
    static let entry = ModelEntry(uuid: "playground-scripted-entry", providerInstanceId: "playground-scripted",
                                  model: LLMModel(id: "playground-scripted", displayName: "Playground (scripted)",
                                                  provider: ProviderType.apple.rawValue))
}

/// The playground's long-lived parts.
@MainActor
final class EditorChatPlaygroundModel: ObservableObject {
    let host: PlaygroundEditorHost
    let session: EditorChatSession
    let scripted: Bool

    init(scripted: Bool = EditorChatPlaygroundLaunch.scripted, demo: Bool = EditorChatPlaygroundLaunch.demo) {
        self.scripted = scripted
        let id = demo ? "demo-\(UUID().uuidString.prefix(8))" : "playground"
        let host = PlaygroundEditorHost(documentRef: DocumentRef(kind: "playground", id: id, name: PlaygroundDocument.title))
        self.host = host
        session = EditorChatSession(ref: host.documentRef, host: host) { ref in
            let vm = await ViewModelCache.shared.vm(for: ref)
            if scripted {
                vm.entryOverride = PlaygroundModel.entry
                vm.agentProviderOverride = { PlaygroundScriptedProvider(model: $0.model) }
                // No title request to a model that isn't there.
                vm.titleGenAttempts = 3
            }
            return vm
        }
    }

    /// Pins line 3 and sends a question, then an edit, each after the last run ended.
    func runDemo() async {
        guard let vm = await waitForChat() else { return }
        host.pin(3)
        for prompt in ["What does this line say?", "Rewrite it shorter"] {
            let replies = vm.messages.filter { $0.role == .assistant }.count
            vm.inputText = EditorChatSend.outgoingText(prompt, chip: host.state.chip)
            vm.send()
            for _ in 0..<300 {
                if !vm.isProcessing, vm.messages.filter({ $0.role == .assistant }).count > replies { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    private func waitForChat() async -> AIChatViewModel? {
        // A cold first launch can take a while to open the chat store.
        for _ in 0..<600 {
            if session.isOpen, let vm = session.vm { return vm }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }
}

/// The playground screen: the document, with the panel over it (phone), beside it (iPad) or over the whole outer
/// display (Duo). A tap selects a line; a long-press makes it the chip. "Ask Senko" opens the panel after ✕.
struct EditorChatPlayground: View {
    @StateObject private var model = EditorChatPlaygroundModel()

    var body: some View { EditorChatPlaygroundScreen(model: model, host: model.host) }
}

private struct EditorChatPlaygroundScreen: View {
    let model: EditorChatPlaygroundModel
    @ObservedObject var host: PlaygroundEditorHost
    @State private var open = true
    @State private var detent = EditorChatPlaygroundLaunch.detent ?? .half
    /// Bumped after the demo to show the panel again at the launch detent (the demo's edit collapsed it).
    @State private var panelKey = 0
    @State private var sideRail = WindowMetrics.hasSideRail()
    @Environment(\.windowSize) private var windowSize

    private var placement: EditorChatPanelPlacement {
        EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize,
                                         idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: EditorChatPlaygroundLaunch.sideRail ?? sideRail)
    }

    var body: some View {
        if EditorChatPlaygroundLaunch.fill {
            fillScreen
        } else {
            overDocument
        }
    }

    /// The panel filling the screen, with a debug empty state, as Code's Senko tab hosts it.
    private var fillScreen: some View {
        EditorChatPanel(session: model.session, state: host.state, idPrefix: "playground",
                        sideRail: EditorChatPlaygroundLaunch.sideRail, placement: .fill,
                        emptyState: AnyView(
                            VStack(spacing: 12) {
                                SenkoMark.image(size: .display).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                                Text(verbatim: "Ask about \(PlaygroundDocument.title)")
                                    .senkoType(.headline)
                                    .foregroundStyle(SenkoColor.ink)
                            }
                            .accessibilityIdentifier("playground.empty")
                        )) {}
            .background(SenkoColor.paper.ignoresSafeArea())
            .task {
                guard EditorChatPlaygroundLaunch.demo else { return }
                await model.runDemo()
            }
    }

    private var overDocument: some View {
        ZStack {
            document
                .padding(.trailing, open ? sideInset : 0)
            if open {
                EditorChatPanel(session: model.session, state: host.state, idPrefix: "playground",
                                sideRail: EditorChatPlaygroundLaunch.sideRail, initialDetent: detent) { open = false }
                    .id(panelKey)
            }
        }
        .background(SenkoColor.paper.ignoresSafeArea())
        .tracksSideRail($sideRail)
        .task {
            guard EditorChatPlaygroundLaunch.demo else { return }
            await model.runDemo()
            if EditorChatPlaygroundLaunch.detent != nil { panelKey += 1 }
        }
    }

    private var sideInset: CGFloat {
        if case .side(let width) = placement { return width }
        return 0
    }

    private var document: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: PlaygroundDocument.title)
                        .senkoType(.title)
                        .foregroundStyle(SenkoColor.ink)
                    Text(verbatim: "Ask Senko playground · \(model.scripted ? "scripted" : "live") model")
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 8)
                if !open {
                    Button { open = true } label: {
                        Label { Text("Ask Senko") } icon: { SenkoMark.image(size: .inline) }
                    }
                    .buttonStyle(.senko(.primary, fullWidth: false))
                    .accessibilityIdentifier("playground.open")
                }
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(host.lines.enumerated()), id: \.offset) { index, line in
                            row(index + 1, line)
                        }
                    }
                    .padding(.horizontal, 12)
                    // Room to scroll the last line above a half sheet.
                    .padding(.bottom, 480)
                }
                // The line the chat is about stays above the sheet (rows are identified by offset, 0-based).
                .onChange(of: host.selected) { _, line in
                    withSenkoAnimation { proxy.scrollTo(line - 1, anchor: .top) }
                }
                .onAppear { proxy.scrollTo(host.selected - 1, anchor: .top) }
            }
        }
    }

    private func row(_ number: Int, _ line: String) -> some View {
        let selected = host.selected == number
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(number)")
                // style: exception (Document and canvas content: the playground document's line numbers)
                .font(SenkoType.manrope(13, relativeTo: .caption, medium: true))
                .foregroundStyle(SenkoColor.secondary)
                .frame(minWidth: 20, alignment: .trailing)
            Text(verbatim: line)
                // style: exception (Document and canvas content: the playground document's text)
                .font(SenkoType.manrope(17, relativeTo: .body))
                .foregroundStyle(SenkoColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        // style: exception (Document and canvas content: the selected line in the playground document)
        .background(selected ? SenkoColor.ember.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { host.select(number) }
        .onLongPressGesture {
            SenkoHaptics.play(.actionConfirmed)
            host.pin(number)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: Text(verbatim: "Ask about this line")) { host.pin(number) }
    }
}
#endif
