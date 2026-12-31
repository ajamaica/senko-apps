import Combine
import SwiftUI
import UIKit

/// The "Earlier in this document · N messages" fold.
enum EditorChatEarlier {
    /// The messages before the latest user message (queued prompts aside): what the half sheet folds away above the
    /// current exchange. 0 when there is no user message.
    static func count(messages: [ChatMessage]) -> Int {
        messages.lastIndex { $0.role == .user && !$0.isQueued } ?? 0
    }
}

/// The collapsed sheet's line (Android twin: EditorChatReplyLine).
enum EditorChatReplyLine {
    /// The first non-empty line of the latest reply's first visible text block (the internal bridge row is never the
    /// reply). A turn's `content` runs its text parts together with no separator, so it is read only when the reply has
    /// no text blocks. Nil when there is no such line: the panel shows its title.
    static func line(messages: [ChatMessage]) -> String? {
        guard let reply = messages.last(where: { $0.role == .assistant && !$0.isInternalBridge }) else { return nil }
        let texts = reply.blocks.filter { $0.kind == .text }
        let text: String
        if texts.isEmpty {
            text = reply.content
        } else {
            guard let first = texts.first(where: { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
            text = first.content
        }
        return text.split(whereSeparator: \.isNewline)
            .lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }
}

/// The panel's way to Settings when a send finds no model set up (Android twin: EditorChatSettings).
enum EditorChatSettings {
    /// Where "Open AI Settings" goes: Settings › Providers.
    static let url = URL(string: "senko://settings/providers")!

    /// Whether the chat's latest reply is the no-model notice (`AgentTurnRunner.noModelNotice`). A reply that runs
    /// after it (a model set up since) takes its place, so the route goes again.
    static func needsSetup(messages: [ChatMessage]) -> Bool {
        guard let reply = messages.last(where: { $0.role == .assistant && !$0.isInternalBridge }) else { return false }
        return reply.error == AgentTurnRunner.noModelNotice
    }

    /// Opens Settings › Providers (an editor that hosts the panel closes itself first; see its own route).
    @MainActor static func open() {
        UIApplication.shared.open(url)
    }
}

/// How much of the sheet's container the keyboard covers, so the sheet rides up by exactly that (a container that
/// stops above the window's bottom is covered less than the keyboard's height).
enum EditorChatKeyboard {
    /// Both frames in window coordinates; 0 with no keyboard or none over the container.
    static func overlap(keyboard: CGRect?, container: CGRect) -> CGFloat {
        guard let keyboard, !keyboard.isEmpty, keyboard.intersects(container) else { return 0 }
        return min(container.height, max(0, container.maxY - keyboard.minY))
    }
}

/// The Ask Senko chat panel an editor hosts over or beside its document: header (Senko mark, "Ask Senko", the context
/// line, model, expand / collapse, ✕), the "Earlier" fold, the chat's own transcript, "Updated by Senko" with Undo, the
/// selection chip and the chat composer. It picks its container from `EditorChatPanelPlacement`: the phone's
/// three-detent sheet or a side panel on the trailing edge. On iPhone Duo's outer display it is the phone sheet with
/// model and ✕ in the side rail (user rule); the size button stays in the sheet. It opens the session when it appears; ✕ closes it, and the session closing (✕ or the app going to the
/// background) calls `onClose` so the editor can take the panel away. A send that finds no model set up shows "Open AI
/// Settings" at the top of the conversation; `onOpenSettings` lets the editor save and close before Settings opens.
/// Two additions are off unless a caller asks: `placement` (`.fill`, Code's Senko tab and pane) and `emptyState`, shown in
/// the transcript's place while the chat has no messages.
struct EditorChatPanel: View {
    @ObservedObject var session: EditorChatSession
    @ObservedObject var state: EditorPanelState
    let idPrefix: String
    let onClose: () -> Void
    /// A test / debug-playground override for Duo's side rail; nil (the app's value) follows the window
    /// (`WindowMetrics.hasSideRail`). `true` on a device without a rail hides ✕ and the model button, since they move
    /// into a rail that isn't there; `false` on a Duo puts them back in the header.
    private let sideRailOverride: Bool?
    /// The phone sheet's detent when the panel appears: half (spec) unless the debug playground asks for another.
    private let initialDetent: EditorChatDetent
    /// How far down Duo's side rail model and ✕ go: below an editor's own bar item that the system keeps in the rail.
    private let railTopInset: CGFloat
    /// "Open AI Settings": nil opens Settings › Providers as it is; an editor passes its own route, which closes the
    /// editor (every change saved) first.
    private let onOpenSettings: (() -> Void)?
    /// The user's ✕ only, after `onClose`: an editor that took the keyboard from its document gives it back here, never
    /// on a close of its own (Done, Stop, the app going to the background).
    private let onUserClose: (() -> Void)?
    /// The caller's placement (`.fill`); nil follows the window (`EditorChatPanelPlacement.resolve`).
    private let placementOverride: EditorChatPanelPlacement?
    /// Shown in the transcript's place while the chat has no messages; nil shows the (empty) transcript.
    private let emptyState: AnyView?
    /// Minimize in the ✕'s place: the host hides the panel and the session stays attached, so Senko keeps working (the
    /// Browser, whose Ask button brings it back). nil keeps ✕.
    private let onMinimize: (() -> Void)?
    /// The Earlier pill says "in this chat", not "in this document" (the Browser has no document).
    private let earlierInChat: Bool

    @Environment(\.windowSize) private var windowSize
    @State private var sideRail = WindowMetrics.hasSideRail()

    init(session: EditorChatSession, state: EditorPanelState, idPrefix: String, sideRail: Bool? = nil,
         initialDetent: EditorChatDetent = .half, railTopInset: CGFloat = 0, onOpenSettings: (() -> Void)? = nil,
         onUserClose: (() -> Void)? = nil, placement: EditorChatPanelPlacement? = nil, emptyState: AnyView? = nil,
         onMinimize: (() -> Void)? = nil, earlierInChat: Bool = false,
         onClose: @escaping () -> Void) {
        self.session = session
        self.state = state
        self.idPrefix = idPrefix
        self.sideRailOverride = sideRail
        self.initialDetent = initialDetent
        self.railTopInset = railTopInset
        self.onOpenSettings = onOpenSettings
        self.onUserClose = onUserClose
        self.placementOverride = placement
        self.emptyState = emptyState
        self.onMinimize = onMinimize
        self.earlierInChat = earlierInChat
        self.onClose = onClose
    }

    private var railActions: Bool { sideRailOverride ?? sideRail }

    private var placement: EditorChatPanelPlacement {
        if let placementOverride { return placementOverride }
        return EditorChatPanelPlacement.resolve(windowSize: windowSize.orKeyWindowSize,
                                         idiom: UIDevice.current.userInterfaceIdiom,
                                         hasSideRail: railActions)
    }

    var body: some View {
        Group {
            if let vm = session.vm {
                EditorChatPanelBody(vm: vm, session: session, state: state, idPrefix: idPrefix, placement: placement,
                                    railActions: railActions && (placement == .sheet || placement == .fill),
                                    initialDetent: initialDetent, railTopInset: railTopInset,
                                    onOpenSettings: onOpenSettings ?? { EditorChatSettings.open() },
                                    onUserClose: onUserClose, emptyState: emptyState, onMinimize: onMinimize,
                                    earlierInChat: earlierInChat)
            } else {
                Color.clear
            }
        }
        .tracksSideRail($sideRail)
        .task { await session.open() }
        // Closed by ✕ or by the app going to the background: the editor takes the panel away.
        .onReceive(session.closed) { onClose() }
    }
}

/// The panel once its chat is known.
private struct EditorChatPanelBody: View {
    @ObservedObject var vm: AIChatViewModel
    let session: EditorChatSession
    @ObservedObject var state: EditorPanelState
    let idPrefix: String
    let placement: EditorChatPanelPlacement
    /// Duo's outer display: model and ✕ go in the side rail instead of the sheet's header.
    let railActions: Bool
    let railTopInset: CGFloat
    let onOpenSettings: () -> Void
    let onUserClose: (() -> Void)?
    let emptyState: AnyView?
    let onMinimize: (() -> Void)?
    let earlierInChat: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var detent: EditorChatDetent
    /// The sheet's height while a finger drags it; nil at rest.
    @State private var dragHeight: CGFloat?
    @State private var catching = SenkoPanelCatch()
    @GestureState private var isDragging = false
    @State private var composerHeight: CGFloat = 0
    @State private var replyLineHeight: CGFloat = Self.replyLineMinHeight
    /// The sheet's grabber and full header, and its Updated row and chip: with the composer, the parts that keep their
    /// size, so half can be raised until the transcript has room (`halfFloor`).
    @State private var headerBlockHeight: CGFloat = 0
    @State private var extrasHeight: CGFloat = 0
    /// The keyboard's frame in window coordinates while it shows.
    @State private var keyboardFrame: CGRect?
    @State private var focus = false
    @State private var choosingModel = false
    /// The sheet collapsed by itself for the current message; the user's own drag wins until the next one.
    @State private var autoCollapsed = false
    /// The sheet is short of room (`EditorChatShortRoom` below `.full`).
    @State private var shortOfRoom = false

    /// One transcript line at the current text size: a transcript with less room than this is left out, so a cut row
    /// of glyphs never shows.
    @ScaledMetric(relativeTo: .body) private var transcriptLine: CGFloat = 22

    static let grabberHeight: CGFloat = 20
    static let replyLineMinHeight: CGFloat = 52
    static let composerBottomPadding: CGFloat = 8
    /// The least the half sheet leaves for the Earlier pill and the transcript.
    static let minConversationHeight: CGFloat = 160

    init(vm: AIChatViewModel, session: EditorChatSession, state: EditorPanelState, idPrefix: String,
         placement: EditorChatPanelPlacement, railActions: Bool, initialDetent: EditorChatDetent, railTopInset: CGFloat = 0,
         onOpenSettings: @escaping () -> Void, onUserClose: (() -> Void)? = nil, emptyState: AnyView? = nil,
         onMinimize: (() -> Void)? = nil, earlierInChat: Bool = false) {
        self.vm = vm
        self.session = session
        self.state = state
        self.idPrefix = idPrefix
        self.placement = placement
        self.railActions = railActions
        self.railTopInset = railTopInset
        self.onOpenSettings = onOpenSettings
        self.onUserClose = onUserClose
        self.emptyState = emptyState
        self.onMinimize = onMinimize
        self.earlierInChat = earlierInChat
        _detent = State(initialValue: initialDetent)
    }

    private func id(_ part: EditorChatPanelID) -> String { part.id(idPrefix) }

    private var latestUserMessageID: UUID? { vm.messages.last { $0.role == .user && !$0.isQueued }?.id }

    var body: some View {
        container
            .onChange(of: latestUserMessageID) { _, _ in
                autoCollapsed = false
                // Short of room, Send puts the keyboard away, so the answer and Updated with Undo get the room it took
                // (as the editors' old Ask cards did).
                if shortOfRoom { focus = false }
            }
            .onChange(of: state.senkoEditing) { was, now in
                // Once per message, so the user watches the document change; a drag back up is left alone.
                guard !was, now, !autoCollapsed, placement == .sheet else { return }
                autoCollapsed = true
                // The keyboard goes too, or it and the collapsed sheet cover the edit (EditorChatEditKeyboard); a
                // follow-up being typed keeps it.
                if EditorChatEditKeyboard.dismissesOnEdit(shortOfRoom: shortOfRoom, draft: vm.inputText) { focus = false }
                move(to: .collapsed)
            }
            .onChange(of: placement) { _, _ in
                // A rotation or an unfold can take the sheet away mid-drag, and then no end or cancel is reported.
                dragHeight = nil
                catching.end()
            }
            .sheet(isPresented: $choosingModel) {
                NavigationStack {
                    SessionModelPicker(sessionId: vm.sessionId) { await vm.ensureSessionReturningId() }
                }
                .presentationDetents([.large])
            }
    }

    @ViewBuilder private var container: some View {
        switch placement {
        case .sheet: sheet
        case .side(let width): side(width: width)
        case .fill: fill
        }
    }

    // MARK: Containers

    /// The phone's sheet, hung from the bottom of the editor and riding up with the keyboard.
    private var sheet: some View {
        GeometryReader { proxy in
            let keyboard = EditorChatKeyboard.overlap(keyboard: keyboardFrame, container: proxy.frame(in: .global))
            let container = proxy.size.height
            let top = proxy.safeAreaInsets.top
            let bottom = keyboard > 0 ? 0 : proxy.safeAreaInsets.bottom
            let collapsed = Self.grabberHeight + replyLineHeight + composerHeight + Self.composerBottomPadding + bottom
            // A short window (a landscape phone): one-row header holding Updated and Undo, and half a few transcript
            // lines below full (EditorChatSheetMetrics.isShort, shortHalf).
            let short = EditorChatSheetMetrics.isShort(container: container, topInset: top)
            let full = container - top
            // Short of room (large text, keyboard up): the header, then Updated and the chip, give way to the composer.
            let resolveRoom = { (height: CGFloat) in
                EditorChatShortRoom.resolve(height: height, grabber: Self.grabberHeight,
                                            header: max(0, headerBlockHeight - Self.grabberHeight),
                                            compactRow: replyLineHeight, extras: extrasHeight,
                                            composer: composerHeight, composerPadding: Self.composerBottomPadding,
                                            bottom: bottom)
            }
            // What a sheet resolved to `room` shows besides the transcript: grabber, header (or the one-line reply row, or
            // neither), Updated and the chip, composer and the bottom inset.
            let shownFixed = { (room: EditorChatShortRoom) -> CGFloat in
                Self.grabberHeight
                    + (room == .full ? max(0, headerBlockHeight - Self.grabberHeight)
                        : room.showsCompactRow ? replyLineHeight : 0)
                    + (room.showsExtras ? extrasHeight : 0)
                    + composerHeight + Self.composerBottomPadding + bottom
            }
            let fixed = headerBlockHeight + extrasHeight + composerHeight + Self.composerBottomPadding + bottom
            // Half rises (up to full) until the fixed parts leave the conversation its least: a small phone, large text.
            // A short window counts what full actually shows (at large text the one-line row, not the header).
            let floor = headerBlockHeight == 0 ? 0
                : short ? EditorChatSheetMetrics.shortHalf(full: full, fixed: shownFixed(resolveRoom(full)),
                                                           line: transcriptLine)
                : fixed + Self.minConversationHeight
            let room = max(0, container - keyboard - top)
            let rest = EditorChatSheetMetrics.visibleHeight(detent, container: container, topInset: top,
                                                            collapsedHeight: collapsed, keyboard: keyboard, halfFloor: floor)
            let drawn = dragHeight.map {
                EditorChatSheetMetrics.draggedHeight($0, collapsedHeight: collapsed, room: room, most: container - keyboard)
            } ?? rest
            // Pulled shorter than collapsed, the sheet sinks past the bottom edge; its content is laid out as collapsed.
            let least = min(collapsed, room, rest)
            let height = max(drawn, least)
            let collapsedNow = detent == .collapsed && dragHeight == nil
            // Half can reach full (large text, small screen): Expand would do nothing there.
            let halfIsFull = EditorChatSheetMetrics.height(.half, container: container, topInset: top,
                                                           collapsedHeight: collapsed, halfFloor: floor) >= container - top
            // Nor would Collapse from full (half is the same height): no size button there either, except collapsed's Expand.
            let expandable = !(detent != .collapsed && halfIsFull)
            let shortRoom = collapsedNow || headerBlockHeight == 0 ? EditorChatShortRoom.full : resolveRoom(height)
            // Less than a line left: no transcript rather than a cut row of glyphs.
            let showsTranscript = height - shownFixed(shortRoom) >= transcriptLine
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    grabber(container: container, top: top, collapsed: collapsed)
                        .onChange(of: shortRoom, initial: true) { _, now in shortOfRoom = now != .full }
                    if collapsedNow {
                        replyLine()
                    } else if shortRoom == .full {
                        header(expandable: expandable, railActions: railActions, short: short)
                    } else if shortRoom.showsCompactRow {
                        replyLine(expandable: expandable)
                    }
                }
                .contentShape(Rectangle())
                .gesture(drag(container: container, top: top, collapsed: collapsed, rest: rest, floor: floor, room: room))
                .senkoDragCancelled(isDragging: isDragging, catching: catching) { settle(to: detent) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    // Measured only while the header shows, so hiding it never feeds back into `shortRoom`.
                    if !collapsedNow, shortRoom == .full { headerBlockHeight = height }
                }
                if !collapsedNow {
                    // Only this part gives way when room is short; the header, Updated, chip and composer keep theirs.
                    VStack(spacing: 0) {
                        settingsRow
                        // At accessibility sizes the pill would take the transcript's room; Expand does the same.
                        // A short window's half has room for a few lines only: Expand there too.
                        if showsTranscript {
                            if detent == .half, dragHeight == nil, !typeSize.isAccessibilitySize, !short { earlier }
                            transcript
                        }
                    }
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .clipped()
                    if shortRoom.showsExtras {
                        extras(short: short)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { extrasHeight = $0 }
                    }
                }
                composer
                Color.clear.frame(height: bottom)
            }
            .frame(maxWidth: .infinity)
            .senkoPanel(at: drawn, catching: catching) { sheet, drawn in
                sheet.frame(height: max(drawn, least), alignment: .top)
                    .frame(height: max(drawn, 0), alignment: .top)
            }
            // Its own box only: spread under the side rail it would take the touches of the buttons there.
            .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: SenkoRadius.lg, topTrailingRadius: SenkoRadius.lg))
            .overlay(UnevenRoundedRectangle(topLeadingRadius: SenkoRadius.lg, topTrailingRadius: SenkoRadius.lg)
                .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, y: -2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id(.panel))
            .padding(.bottom, keyboard)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .preference(key: EditorChatCollapsedTopKey.self, value: proxy.frame(in: .global).maxY - keyboard - collapsed)
            .preference(key: EditorChatSheetTopKey.self, value: proxy.frame(in: .global).maxY - keyboard - rest)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .ignoresSafeArea(.keyboard)
        .onReceive(Self.keyboardFrames) { keyboardFrame = $0 }
        .sideRailActions(railActions, topInset: railTopInset) {
            modelButton
            closeButton
        }
    }

    /// Beside the document on the trailing edge (leading in right-to-left): the same content, no detents.
    private func side(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                header(expandable: false)
                settingsRow
                transcript
                extras()
                composer
            }
            .frame(width: width)
            .background(SenkoColor.paper)
            .overlay(alignment: .leading) { Rectangle().fill(SenkoColor.line).frame(width: 0.5) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id(.panel))
        }
    }

    /// The whole container (Code's stage and pane): the side panel's content with no grabber, detents, size button or
    /// ✕, since the container's own chrome (a tool strip, a pane) is what leaves it; Minimize shows where the caller has it. SwiftUI's keyboard avoidance raises the
    /// composer as in the chat screen. On Duo's outer display model and Minimize go in the side rail, below the caller's own rail
    /// items (`railTopInset`).
    private var fill: some View {
        VStack(spacing: 0) {
            header(expandable: false, railActions: railActions, closable: onMinimize != nil)
                // Code's fill only: a gap and a hairline, so a transcript line scrolled under the header's edge never
                // reads as part of it. The sheet and side placements are unchanged.
                .padding(.bottom, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
            settingsRow
            // Kept inside its container: a narrow pane's list never draws over the header or the next column.
            transcript.clipped()
            extras()
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Beside the rail its own box only: spread under it, the paper would cover the container's buttons there.
        .background(SenkoColor.paper, ignoresSafeAreaEdges: railActions ? [] : .all)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id(.panel))
        .sideRailActions(railActions, topInset: railTopInset) {
            modelButton
            if onMinimize != nil { closeButton }
        }
    }

    // MARK: Parts

    private func grabber(container: CGFloat, top: CGFloat, collapsed: CGFloat) -> some View {
        Capsule().fill(SenkoColor.line).frame(width: 36, height: 5)
            .frame(maxWidth: .infinity, minHeight: Self.grabberHeight)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(Text("Resize Ask Senko"))
            .accessibilityValue(Text(detentName))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(to: detent == .collapsed ? .half : .full)
                case .decrement: move(to: detent == .full ? .half : .collapsed)
                @unknown default: break
                }
            }
            .accessibilityIdentifier(id(.grabber))
    }

    private var detentName: String {
        switch detent {
        case .collapsed: String(localized: "Collapsed")
        case .half: String(localized: "Half height")
        case .full: String(localized: "Full height")
        }
    }

    /// The mark and titles, then model, expand / collapse and ✕ (model and ✕ in Duo's side rail instead). At accessibility text sizes the buttons go on their own
    /// row under the titles, so the title keeps the width to stay readable.
    /// `closable`: false where the container closes nothing (`.fill` with no Minimize): no ✕.
    private func header(expandable: Bool, railActions: Bool = false, short: Bool = false, closable: Bool = true) -> some View {
        Group {
            if short {
                // A short window: one row, so the transcript keeps its room. After Senko's change it is the Updated row
                // (Updated by Senko, Undo); before, the title with the context line inline and cut short.
                HStack(alignment: .center, spacing: 8) {
                    if case .none = state.undo {
                        shortHeaderTitle
                    } else {
                        if case .unavailable(let reason) = state.undo {
                            // Why Undo is off, in the label's place (VoiceOver reads it on Undo too).
                            Text(reason)
                                .senkoType(.caption)
                                .foregroundStyle(SenkoColor.secondary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityHidden(true)
                        } else {
                            updatedLabel(oneLine: true)
                        }
                        undoButton
                    }
                    Spacer(minLength: 4)
                    if !railActions { modelButton }
                    if expandable { sizeButton }
                    if !railActions, closable { closeButton }
                }
                .padding(.bottom, 4)
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    headerTitle
                    if !railActions || expandable {
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            if !railActions { modelButton }
                            if expandable { sizeButton }
                            if !railActions, closable { closeButton }
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    headerTitle
                    Spacer(minLength: 4)
                    if !railActions { modelButton }
                    if expandable { sizeButton }
                    if !railActions, closable { closeButton }
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, 4)
        // Never squeezed (its text would draw into the transcript): the transcript gives way instead.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id(.header))
    }

    private var headerTitle: some View {
        HStack(alignment: .center, spacing: 8) {
            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ask Senko")
                    .senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !state.contextLine.isEmpty {
                    Text(state.contextLine)
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(id(.context))
                }
            }
        }
    }

    /// The short window's title: mark, "Ask Senko" and the context line on one line, the context line cut first.
    private var shortHeaderTitle: some View {
        HStack(alignment: .center, spacing: 8) {
            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            Text("Ask Senko")
                .senkoType(.headline)
                .foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            if !state.contextLine.isEmpty {
                Text(state.contextLine)
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier(id(.context))
            }
        }
    }

    /// Collapsed: the Senko mark and the last reply's first line, with expand and ✕ (R2: expand shows here too).
    /// `expandable`: false where half already reaches full (a short window at large text), so no Expand that does nothing.
    private func replyLine(expandable: Bool = true) -> some View {
        HStack(spacing: 8) {
            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            Text(lastReplyLine)
                .senkoType(.body)
                .foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if expandable { sizeButton }
            if !railActions { closeButton }
        }
        .padding(.leading, 16).padding(.trailing, 4)
        .frame(minHeight: Self.replyLineMinHeight)
        // Never squeezed into the transcript (a short window at large text): the transcript gives way.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { replyLineHeight = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id(.header))
    }

    private var lastReplyLine: String {
        EditorChatReplyLine.line(messages: vm.messages) ?? String(localized: "Ask Senko")
    }

    private var modelButton: some View {
        Button { choosingModel = true } label: { SenkoCircleLabel(symbol: "cpu") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel(Text("Model"))
            .accessibilityIdentifier(id(.model))
    }

    /// Expand at collapsed and half, collapse at full (R2).
    @ViewBuilder private var sizeButton: some View {
        if detent == .full {
            Button { move(to: .half) } label: { SenkoCircleLabel(symbol: "chevron.down") }
                .buttonStyle(.senkoCircle)
                .accessibilityLabel(Text("Collapse"))
                .accessibilityIdentifier(id(.collapse))
        } else {
            Button { move(to: detent == .collapsed ? .half : .full) } label: { SenkoCircleLabel(symbol: "chevron.up") }
                .buttonStyle(.senkoCircle)
                // Its own key: the catalog's "Expand" is Office Draft's rewrite chip ("elaborate"); this one grows the panel.
                .accessibilityLabel(Text("Expand panel"))
                .accessibilityIdentifier(id(.expand))
        }
    }

    /// ✕, or Minimize where the host keeps Senko working with the panel hidden (`onMinimize`).
    @ViewBuilder private var closeButton: some View {
        if let onMinimize {
            Button { onMinimize() } label: { SenkoCircleLabel(symbol: "arrow.down.right.and.arrow.up.left") }
                .buttonStyle(.senkoCircle)
                .accessibilityLabel(Text("Minimize Ask Senko"))
                .accessibilityIdentifier(id(.minimize))
        } else {
            dismissButton
        }
    }

    private var dismissButton: some View {
        Button {
            session.close()
            onUserClose?()
        } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle)
            // Not just "Close": on Duo's rail it sits by the editor's own Done.
            .accessibilityLabel(Text("Close Ask Senko"))
            .accessibilityIdentifier(id(.close))
    }

    private func earlierTitle(_ count: Int) -> LocalizedStringKey {
        earlierInChat ? "Earlier in this chat · \(count) messages" : "Earlier in this document · \(count) messages"
    }

    @ViewBuilder private var earlier: some View {
        let count = EditorChatEarlier.count(messages: vm.messages)
        if count > 0 {
            Button { move(to: .full) } label: {
                Label(earlierTitle(count), systemImage: "clock.arrow.circlepath")
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.secondary)
                    .padding(.horizontal, SenkoSpace.s14).padding(.vertical, SenkoSpace.s6)
                    .background(SenkoColor.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id(.earlier))
        }
    }

    /// "Open AI Settings" after a send found no model set up (the transcript shows the notice itself): icon and label,
    /// at least 44 pt, at the top of the conversation. It goes once a reply runs (Android twin: SettingsRow).
    @ViewBuilder private var settingsRow: some View {
        if EditorChatSettings.needsSetup(messages: vm.messages) {
            Button(action: onOpenSettings) {
                Label(AppLocalized("Open AI Settings"), systemImage: "gearshape")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.senko(.secondary, fullWidth: false))
            .frame(minHeight: 44)
            .accessibilityIdentifier(id(.settings))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 4)
        }
    }

    /// The chat has nothing to show: no messages, and no stored session whose history hasn't been read yet (so a chat
    /// with history never flashes the empty state while it loads).
    private var showsEmptyState: Bool {
        emptyState != nil && vm.messages.isEmpty && !vm.isLoadingSession && (vm.sessionId == nil || vm.hasCompletedInitialLoad)
    }

    /// The suggestions take the transcript's room while the chat is empty; the transcript stays (no height), so a
    /// stored chat still loads and takes over once its messages arrive.
    /// Hidden while the composer holds a draft, so a tap never overwrites it.
    private var showsSuggestions: Bool {
        vm.messages.isEmpty && !state.suggestions.isEmpty
            && vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The chat's transcript, with the caller's empty state over it while the chat has no messages. The transcript stays
    /// underneath, so it still loads a stored chat's history when it appears.
    private var transcript: some View {
        ZStack {
            VStack(spacing: 0) {
                suggestions
                EditorChatTranscript(vm: vm, composerHeight: 0, onEdit: { _ in
                    if detent == .collapsed { move(to: .half) }
                    focus = true
                })
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(id(.transcript))
                .frame(maxHeight: showsSuggestions ? 0 : .infinity)
                .accessibilityHidden(showsSuggestions || showsEmptyState)
            }
            if showsEmptyState, let emptyState {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Its own box only: under Duo's side rail the paper would take the touches of the buttons there, clipped
                    // from sight or not.
                    .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The editor's suggestions while the chat is empty: icon + label rows; a tap sends the row's prompt.
    @ViewBuilder private var suggestions: some View {
        if showsSuggestions {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(state.suggestions) { suggestion in
                        Button { send(suggestion) } label: {
                            Label { Text(suggestion.label).fixedSize(horizontal: false, vertical: true) } icon: {
                                Image(systemName: suggestion.symbol).foregroundStyle(SenkoColor.ember)
                            }
                            .senkoType(.body)
                            .foregroundStyle(SenkoColor.ink)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, SenkoSpace.s14)
                            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous)
                                .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(EditorChatPanelID.suggestion(idPrefix, suggestion.id))
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func send(_ suggestion: EditorPanelSuggestion) {
        guard !vm.isProcessing, vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        vm.inputText = suggestion.prompt
        guard suggestion.sends else {
            // The user finishes it (Find's search term) and sends.
            if detent == .collapsed { move(to: .half) }
            focus = true
            return
        }
        vm.forceScrollToBottom.send()
        vm.send(byPerson: true)
    }

    /// Under the transcript: the Updated row and the chip.
    /// `short`: a short window, whose header row holds Updated and Undo.
    private func extras(short: Bool = false) -> some View {
        VStack(spacing: 0) {
            if !short { updatedRow }
            chip
        }
    }

    /// The short window's header Undo: Undo, or Undo turned off with the reason as its value.
    @ViewBuilder private var undoButton: some View {
        switch state.undo {
        case .none:
            EmptyView()
        case .available:
            Button { state.onUndo() } label: { Label("Undo", systemImage: "arrow.uturn.backward").lineLimit(1) }
                .buttonStyle(.senko(.secondary, fullWidth: false))
                .fixedSize()
                .accessibilityIdentifier(id(.undo))
        case .unavailable(let reason):
            Button {} label: { Label("Undo", systemImage: "arrow.uturn.backward").lineLimit(1) }
                .buttonStyle(.senko(.secondary, fullWidth: false))
                .fixedSize()
                .disabled(true)
                .accessibilityValue(Text(reason))
                .accessibilityIdentifier(id(.undoOff))
        }
    }

    @ViewBuilder private var updatedRow: some View {
        switch state.undo {
        case .none:
            EmptyView()
        case .available:
            VStack(alignment: .leading, spacing: 2) {
                updatedLayout {
                    updatedLabel()
                    Button { state.onUndo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.senko(.secondary, fullWidth: false))
                        .accessibilityIdentifier(id(.undo))
                }
                updatedNote
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
        case .unavailable(let reason):
            VStack(alignment: .leading, spacing: 2) {
                updatedLayout {
                    updatedLabel()
                    Button {} label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.senko(.secondary, fullWidth: false))
                        .disabled(true)
                        // VoiceOver reads "Undo", then why it's off.
                        .accessibilityValue(Text(reason))
                        .accessibilityIdentifier(id(.undoOff))
                }
                Text(reason)
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                updatedNote
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
        }
    }

    /// The host's line under Updated (`EditorPanelState.updatedNote`), if any.
    @ViewBuilder private var updatedNote: some View {
        if let note = state.updatedNote {
            Text(verbatim: note)
                .senkoType(.caption)
                .foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id(.updated) + ".note")
        }
    }

    /// "Updated by Senko" and Undo side by side, or stacked at accessibility text sizes so neither is cut.
    private func updatedLayout<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// `oneLine`: the short window's header row, where the label is cut short rather than wrapped.
    private func updatedLabel(oneLine: Bool = false) -> some View {
        Label {
            Text("Updated by Senko").lineLimit(oneLine ? 1 : nil).fixedSize(horizontal: false, vertical: !oneLine)
        } icon: {
            SenkoMark.image(size: .small).foregroundStyle(SenkoColor.ember)
        }
        .senkoType(.footnote, emphasis: true)
        .foregroundStyle(SenkoColor.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id(.updated))
    }

    @ViewBuilder private var chip: some View {
        if let chip = state.chip {
            HStack(spacing: 4) {
                Text(chip.label)
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(2)
                    .padding(.leading, SenkoSpace.s12)
                Button { state.onRemoveChip() } label: {
                    Image(systemName: "xmark").senkoIcon(SenkoIconSize.small, weight: .semibold)
                        .foregroundStyle(SenkoColor.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Remove \(chip.label)"))
                .accessibilityIdentifier(id(.chipRemove))
            }
            .background(SenkoColor.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id(.chip))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 4)
        }
    }

    private var composer: some View {
        EditorChatComposer(vm: vm, state: state, idPrefix: idPrefix, focus: $focus, onHeight: { composerHeight = $0 })
            .padding(.horizontal, 8).padding(.bottom, Self.composerBottomPadding)
    }

    // MARK: Movement

    private func move(to target: EditorChatDetent) {
        withSenkoAnimation(.standard, reduceMotion: reduceMotion) {
            detent = target
            dragHeight = nil
        }
    }

    /// `move` for a finger that let go.
    private func settle(to target: EditorChatDetent) {
        withAnimation(reduceMotion ? nil : SenkoMotion.settle) {
            detent = target
            dragHeight = nil
        }
    }

    private func drag(container: CGFloat, top: CGFloat, collapsed: CGFloat, rest: CGFloat, floor: CGFloat,
                      room: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                // The sheet moved by itself under the finger (`move`): take it over again from where it is drawn.
                if dragHeight == nil { catching.end() }
                catching.follow(-value.translation.height, rest: rest,
                                in: EditorChatSheetMetrics.dragRange(collapsedHeight: collapsed, room: room)) {
                    dragHeight = rest + $0
                }
            }
            .onEnded { value in
                let lifted = rest + catching.end() - value.translation.height
                let target = EditorChatSheetMetrics.snap(offsetHeight: lifted, velocity: value.velocity.height,
                                                         container: container, topInset: top, collapsedHeight: collapsed,
                                                         halfFloor: floor)
                settle(to: target)
            }
    }

    /// The keyboard's end frame in key-window coordinates as it moves; nil when it hides.
    private static var keyboardFrames: AnyPublisher<CGRect?, Never> {
        let center = NotificationCenter.default
        let change = center.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            .compactMap { note -> CGRect?? in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return nil }
                return MainActor.assumeIsolated { () -> CGRect?? in
                    guard let window = WindowMetrics.keyWindow, let screen = window.windowScene?.screen else { return nil }
                    // The end frame is in screen coordinates.
                    return .some(window.coordinateSpace.convert(frame, from: screen.coordinateSpace))
                }
            }
        let hide = center.publisher(for: UIResponder.keyboardWillHideNotification).map { _ in CGRect?.none }
        return change.merge(with: hide).eraseToAnyPublisher()
    }
}
