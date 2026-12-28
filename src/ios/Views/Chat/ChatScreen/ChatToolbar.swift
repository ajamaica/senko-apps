import SwiftUI

// The chat's navigation bar: the title button (model picker) and the "…"
// options sheet, hosted so that streaming never rebuilds them.
//
// Why the host: AIChatView's body runs on every streaming token. With the
// `.toolbar` on that body, each pass handed the navigation bar a new toolbar
// value, which UIKit re-pushed — refreshing an *open* menu under the user's
// finger. The toolbar now lives in `ChatToolbarHost`, an Equatable view whose
// key holds everything the bar displays; while the key is unchanged its body
// (and the toolbar builder) never runs. `.equatable()` at the call site is
// required: without it SwiftUI never consults `==` for this generic view.

#if DEBUG
/// Counters showing whether the toolbar gate holds during streaming:
/// `toolbarPass` ticks per chat body pass, `titleEval` per host body run.
/// Grep the log for [NavbarEval].
enum NavbarEvalStats {
    static var toolbarPass = 0
    static var titleEval = 0
    static var menuEval = 0
    static let logger = AppLogger(category: "NavbarEval")
}
#endif

/// Everything the title shows or that must refresh it. Fields that are not
/// drawn directly are here because a change to them has to reach the bar
/// (the fallback pulse frames, the Face ID blur).
struct NavTitleKey: Equatable {
    let sessionTitle: String?
    let canEditTitle: Bool
    let soulName: String
    let spokenRepliesEnabled: Bool
    let modelName: String
    let isGroupBound: Bool
    /// Codex Fast Mode bolt.
    let showFastBolt: Bool
    let resolvedText: String?
    let hasBinding: Bool
    let hasProviders: Bool
    let showThinkingBadge: Bool
    let thinkingLevelName: String
    let fallbackTrigger: Int
    /// The fallback pulse (six steps over ~1.75 s) renders inside the gate.
    let fallbackPulse: Double
    /// The Face ID blur has to lift with the unlock.
    let titleLocked: Bool
    /// Senko started this chat: the title shows the Proactive tag.
    let isProactive: Bool
    /// iPhone Duo's outer display: the title is drawn as a glass bubble over the chat, with no bar behind it.
    var bubble = false
}

/// The whole bar's key: the title's plus the options menu's displayed values.
struct ChatToolbarKey: Equatable {
    let navTitle: NavTitleKey
    let canMoveDraft: Bool
    let messagesEmpty: Bool
    let hasSession: Bool
    let isForcePulling: Bool
    let iCloudSyncEnabled: Bool
    let memoryEnabled: Bool
    let speakEnabled: Bool
    let showEnhancedCacheToggle: Bool
    let enhancedCacheEnabled: Bool
    /// Fast Mode row (Responses-API gpt models only).
    let showFastModeToggle: Bool
    let fastModeEnabled: Bool

    #if DEBUG
    /// Names of the fields that differ, for the [NavbarEval] log.
    func differences(from other: ChatToolbarKey) -> [String] {
        var names: [String] = []
        func note(_ differs: Bool, _ name: String) { if differs { names.append(name) } }
        let a = navTitle, b = other.navTitle
        if a != b {
            note(a.sessionTitle != b.sessionTitle, "sessionTitle")
            note(a.canEditTitle != b.canEditTitle, "canEditTitle")
            note(a.soulName != b.soulName, "soulName")
            note(a.modelName != b.modelName, "modelName")
            note(a.isGroupBound != b.isGroupBound, "isGroupBound")
            note(a.resolvedText != b.resolvedText, "resolvedText")
            note(a.hasBinding != b.hasBinding, "hasBinding")
            note(a.hasProviders != b.hasProviders, "hasProviders")
            note(a.showThinkingBadge != b.showThinkingBadge, "showThinkingBadge")
            note(a.thinkingLevelName != b.thinkingLevelName, "thinkingLevelName")
            note(a.fallbackTrigger != b.fallbackTrigger, "fallbackTrigger")
            note(a.fallbackPulse != b.fallbackPulse, "fallbackPulse")
            note(a.titleLocked != b.titleLocked, "titleLocked")
            note(a.isProactive != b.isProactive, "isProactive")
            note(a.bubble != b.bubble, "bubble")
        }
        note(messagesEmpty != other.messagesEmpty, "messagesEmpty")
        note(hasSession != other.hasSession, "hasSession")
        note(isForcePulling != other.isForcePulling, "isForcePulling")
        note(iCloudSyncEnabled != other.iCloudSyncEnabled, "iCloudSyncEnabled")
        note(memoryEnabled != other.memoryEnabled, "memoryEnabled")
        note(speakEnabled != other.speakEnabled, "speakEnabled")
        note(showEnhancedCacheToggle != other.showEnhancedCacheToggle, "showEnhancedCacheToggle")
        note(enhancedCacheEnabled != other.enhancedCacheEnabled, "enhancedCacheEnabled")
        note(showFastModeToggle != other.showFastModeToggle, "showFastModeToggle")
        note(fastModeEnabled != other.fastModeEnabled, "fastModeEnabled")
        return names
    }
    #endif
}

/// Zero-size view that owns the navigation toolbar, re-built only when its
/// key changes. The content closures are excluded from equality: they are
/// new every parent pass but always render the parent's current state.
struct ChatToolbarHost<Title: View, Trailing: View>: View, Equatable {
    let key: ChatToolbarKey
    @ViewBuilder let title: () -> Title
    @ViewBuilder let trailing: () -> Trailing

    static func == (lhs: Self, rhs: Self) -> Bool {
        let same = lhs.key == rhs.key
        #if DEBUG
        if !same {
            NavbarEvalStats.logger.info("[NavbarEval] host == FALSE diffs=[\(lhs.key.differences(from: rhs.key).joined(separator: ","))]")
        }
        #endif
        return same
    }

    var body: some View {
        #if DEBUG
        let _ = {
            NavbarEvalStats.titleEval += 1
            NavbarEvalStats.logger.info("[NavbarEval] host body run \(NavbarEvalStats.titleEval), chat body pass \(NavbarEvalStats.toolbarPass)")
        }()
        #endif
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .toolbar {
                #if targetEnvironment(macCatalyst)
                ToolbarItem(placement: .principal) { title() }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { trailing() }
                    .sharedBackgroundVisibility(.hidden)
                #else
                ToolbarItem(placement: .principal) { title() }
                ToolbarItem(placement: .topBarTrailing) { trailing() }
                    .sharedBackgroundVisibility(key.navTitle.bubble ? .automatic : .hidden)
                #endif
            }
    }
}

/// The chat's title ("Senko" until it has one) over the model name; tapping changes the model. At accessibility
/// text sizes two lines don't fit the bar, so a single glyph stands in (its
/// accessibility value still names the model).
// style: exception (System alerts, menus and lists: the navigation bar's principal item, title over model, kept as the system bar lays it out)
struct ChatTitleButton: View {
    let key: NavTitleKey
    let largeText: Bool
    let sessionId: String?
    let onSetSpeed: (Float) -> Void
    let onTap: () -> Void

    private var title: String { ChatLayoutRules.titleText(sessionTitle: key.sessionTitle, locked: key.titleLocked) }

    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            Button(action: onTap) {
                Group {
                    if largeText {
                        Image(systemName: "slider.horizontal.3")
                            .senkoIcon(SenkoIconSize.control, weight: .semibold)
                    } else {
                        #if targetEnvironment(macCatalyst)
                        VStack(spacing: SenkoSpace.s2) {
                            HStack(spacing: SenkoSpace.s4) {
                                Text(verbatim: title).senkoType(.body, emphasis: true).lineLimit(1).truncationMode(.tail)
                                if key.isProactive { ProactiveTag() }
                                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small)
                                    .accessibilityHidden(true)
                            }
                            Text(key.modelName)
                                .senkoType(.micro)
                                .foregroundStyle(SenkoColor.secondary)
                                .lineLimit(1)
                        }
                        #else
                        VStack(spacing: SenkoSpace.s2) {
                            // The tag sits beside the title, so the title keeps its two lines.
                            HStack(spacing: SenkoSpace.s4) {
                                Text(verbatim: title).senkoType(.headline).lineLimit(1).truncationMode(.tail)
                                if key.isProactive { ProactiveTag() }
                                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small)
                                    .accessibilityHidden(true)
                            }
                            // Always the model, even when it is Senko's own and the chat has no title yet.
                            Text(key.modelName)
                                .senkoType(.caption)
                                .foregroundStyle(SenkoColor.secondary)
                                .lineLimit(1)
                        }
                        #endif
                    }
                }
                .foregroundStyle(SenkoColor.ink)
                #if targetEnvironment(macCatalyst)
                .padding(.horizontal, SenkoSpace.s10)
                .frame(minWidth: 44, minHeight: 34)
                .contentShape(Capsule())
                #else
                .modifier(SenkoNavigationPicker(floating: key.bubble, iconOnly: largeText))
                #endif
            }
            .buttonStyle(.plain)
            // The button's label replaces its children's, and the large-text glyph has no tag: say it here.
            .accessibilityLabel(key.isProactive
                ? Text("Change model") + Text(verbatim: ", ") + Text(AppLocalized("Started by Senko"))
                : Text("Change model"))
            .accessibilityValue(key.modelName)
            if key.spokenRepliesEnabled {
                ChatSpeechMenu(sessionId: sessionId, onSetSpeed: onSetSpeed)
            }
        }
        // Balance the speaker so toggling spoken replies never moves the model picker off centre.
        .padding(.leading, key.spokenRepliesEnabled ? SenkoControl.hitArea : SenkoSpace.s0)
    }
}

/// The principal item's width cap, on every OS version: a fixed cap keeps a
/// long title truncated at the same point in the steady state and in every
/// frame of an interactive pop (the system otherwise widens it mid-swipe).
/// iOS 18 and earlier also need the bookend spacers to centre it.
struct ChatPrincipalTitle<Content: View>: View {
    let cap: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 19, *) {
            content()
                .frame(maxWidth: cap)
        } else {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                content()
                    .frame(maxWidth: cap)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// iOS 26 extends the chat under the Liquid Glass bar (the collection view
/// insets its content automatically); earlier systems get an opaque bar and
/// report the top safe-area inset.
struct NavBarStyleModifier: ViewModifier {
    @Binding var topSafeAreaInset: CGFloat
    var extendsBehindNavigation: Bool = true
    /// iPhone Duo's outer display: the bar holds only the title (its buttons are in the side rail), so the chat runs
    /// to the top of the screen and the title floats over it as a bubble.
    var floatingTitle = false

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(ChatColors.background, for: .navigationBar)
        #else
        if #available(iOS 26, *) {
            content
                .ignoresSafeArea(.container, edges: extendsBehindNavigation ? .top : [])
                .toolbarBackgroundVisibility(floatingTitle ? .hidden : .visible, for: .navigationBar)
        } else {
            content
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(ChatColors.background, for: .navigationBar)
                .overlay(alignment: .top) {
                    // onGeometryChange (not a GeometryReader writing state from
                    // onChange, which trips the iOS 18 async renderer); its
                    // first call seeds the value.
                    Color.clear
                        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topSafeAreaInset = $0 }
                        .ignoresSafeArea()
                        .frame(height: 0)
                }
        }
        #endif
    }
}

// MARK: - Options

/// The "…" button and its options sheet. A sheet (not a menu) stays readable
/// and stable while the conversation streams. An action runs once the sheet
/// has finished dismissing, so anything it presents doesn't collide with it.
// style: exception (System alerts, menus and lists: a plain bar item with an icon, which the system moves into the Duo side rail)
struct ChatOptionsButton: View {
    var systemRail = false
    let canMoveDraft: Bool
    let messagesEmpty: Bool
    let hasSession: Bool
    let isForcePulling: Bool
    let iCloudSyncEnabled: Bool
    let memoryEnabled: Bool
    let speakEnabled: Bool
    let showEnhancedCacheToggle: Bool
    let enhancedCacheEnabled: Bool
    let showFastModeToggle: Bool
    let fastModeEnabled: Bool

    let onMoveDraft: () -> Void
    let onNewChat: () -> Void
    let onOpenWindow: (() -> Void)?
    let onNewWindow: (() -> Void)?
    let onCompact: () -> Void
    let onClearChat: () -> Void
    let onForceSync: () -> Void
    let onForcePull: () -> Void
    let onOpenTerminal: () -> Void
    let onOpenBrowser: () -> Void
    let onBrowseFiles: () -> Void
    let onSkills: () -> Void
    let onMCPs: () -> Void
    let onMemories: () -> Void
    let setSpeakEnabled: (Bool) -> Void
    let setEnhancedCache: (Bool) -> Void
    let setFastMode: (Bool) -> Void
    let onTokenUsage: () -> Void
    let onCopyRequests: () -> Void
    let onCopySessionData: () -> Void

    @State private var showing = false
    /// The chosen action, run after the sheet's dismissal.
    @State private var queued: (() -> Void)?
    @ObservedObject private var voiceOutput = VoiceOutputState.shared

    var body: some View {
        // The system moves the plain item to Duo’s rail. Keep a single background in both layouts.
        Button { showing = true } label: {
            if systemRail {
                Image(systemName: "ellipsis").senkoIcon(SenkoIconSize.control)
            } else {
                SenkoCircleLabel(symbol: "ellipsis")
            }
        }
        #if targetEnvironment(macCatalyst)
        // style: exception (System alerts, menus and lists: the Mac's plain bar item, a bare glyph when it is the rail item)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("More options")
        .sheet(isPresented: $showing, onDismiss: runQueued) {
            NavigationStack {
                optionsList
                    .senkoSettingsPage()
                    .senkoNavigationTitle(Text("Chat options"))
                    .senkoSheetClose("Done", usesRail: false) { showing = false }
            }
            .tint(SenkoColor.ember)
            .presentationDetents([.fraction(0.7), .large])
            .presentationDragIndicator(.visible)
            .senkoMacSheet(width: 480, height: 560)
        }
    }

    private func runQueued() {
        let action = queued
        queued = nil
        action?()
    }

    /// Closes the sheet; `action` runs when it is gone.
    private func choose(_ action: @escaping () -> Void) {
        queued = action
        showing = false
    }

    private var optionsList: some View {
        List {
            Section {
                row("New chat", icon: "square.and.pencil", action: onNewChat)
                if let onOpenWindow { row("Open in new window", icon: "macwindow.on.rectangle", action: onOpenWindow) }
                if let onNewWindow { row("New chat window", icon: "plus.rectangle.on.rectangle", action: onNewWindow) }
                Toggle(isOn: Binding(get: { voiceOutput.isEnabled }, set: setSpeakEnabled)) {
                    Label("Spoken replies", systemImage: "speaker.wave.2")
                }
                .frame(minHeight: 48)
                // direction: absolute (mirrored by mirroredInRightToLeft)
                if canMoveDraft { row("Move draft to chat", icon: "arrow.turn.up.right", mirrored: true, action: onMoveDraft) }
            }
            .listRowBackground(SenkoColor.surface)

            #if targetEnvironment(macCatalyst)
            Section("On this Mac") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    tile("Terminal", icon: "terminal", action: onOpenTerminal)
                    tile("Browser", icon: "globe", action: onOpenBrowser)
                    tile("Files", icon: "folder", action: onBrowseFiles)
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(SenkoColor.surface)
            #else
            Section("On this phone") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    tile("Terminal", icon: "terminal", action: onOpenTerminal)
                    tile("Browser", icon: "globe", action: onOpenBrowser)
                    tile("Files", icon: "folder", action: onBrowseFiles)
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(SenkoColor.surface)
            #endif

            Section {
                NavigationLink { chatDetails } label: {
                    Label("Chat details", systemImage: "info.circle")
                        .frame(minHeight: 48)
                }
                NavigationLink { advanced } label: {
                    Label("Advanced", systemImage: "slider.horizontal.3")
                        .frame(minHeight: 48)
                }
            }
            .listRowBackground(SenkoColor.surface)

            Section {
                Button(role: .destructive) { choose(onClearChat) } label: {
                    Label("Clear chat", systemImage: "trash")
                        .foregroundStyle(SenkoColor.error)
                        .frame(minHeight: 48)
                }
                .disabled(messagesEmpty)
            }
            .listRowBackground(SenkoColor.surface)
        }
    }

    private var chatDetails: some View {
        List {
            Section {
                row("Skills", icon: "puzzlepiece.extension", action: onSkills)
                row("Connected services", icon: "point.3.connected.trianglepath.dotted", action: onMCPs)
                if memoryEnabled { row("Memory", icon: "brain.head.profile", action: onMemories) }
            }
            .listRowBackground(SenkoColor.surface)
            Section {
                row("Usage", icon: "chart.bar", action: onTokenUsage)
            }
            .listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsPage()
        .senkoNavigationTitle(Text("Chat details"))
    }

    private var advanced: some View {
        List {
            Section {
                row("Compact messages", icon: "arrow.down.right.and.arrow.up.left", action: onCompact)
                    .disabled(messagesEmpty)
            } footer: {
                Text("Summarize older messages to free up room in the conversation.")
            }
            .listRowBackground(SenkoColor.surface)
            if showFastModeToggle || showEnhancedCacheToggle {
                Section("AI options") {
                    if showFastModeToggle {
                        Toggle("Fast mode", isOn: Binding(get: { fastModeEnabled }, set: setFastMode))
                            .frame(minHeight: 48)
                    }
                    if showEnhancedCacheToggle {
                        // Turning it on may ask first (an alert), so it waits for the sheet to go.
                        Toggle("Enhanced cache", isOn: Binding(get: { enhancedCacheEnabled }, set: { on in
                            choose { setEnhancedCache(on) }
                        }))
                        .frame(minHeight: 48)
                    }
                }
                .listRowBackground(SenkoColor.surface)
            }
            if #available(iOS 17.0, *), iCloudSyncEnabled {
                Section("iCloud") {
                    row("Sync now", icon: "icloud.and.arrow.up", action: onForceSync)
                    row("Download latest messages", icon: "icloud.and.arrow.down", action: onForcePull)
                }
                .disabled(!hasSession || isForcePulling)
                .listRowBackground(SenkoColor.surface)
            }
            #if DEBUG
            Section("Diagnostics") {
                row("Copy requests", icon: "doc.on.doc", action: onCopyRequests)
                row("Copy session data", icon: "doc.on.doc", action: onCopySessionData)
            }
            .listRowBackground(SenkoColor.surface)
            #endif
        }
        .senkoSettingsPage()
        .senkoNavigationTitle(Text("Advanced"))
    }

    /// A list row: the title is shown as given.
    /// `mirrored` flips the icon in right-to-left, for a glyph that points along the line and has no forward variant.
    private func row(_ title: String, icon: String, mirrored: Bool = false, action: @escaping () -> Void) -> some View {
        Button { choose(action) } label: {
            Label { Text(title) } icon: { Image(systemName: icon).mirroredInRightToLeft(mirrored) }
                .foregroundStyle(SenkoColor.ink)
                .frame(minHeight: 48)
        }
    }

    /// A square tool tile in "On this phone".
    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button { choose(action) } label: {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .senkoIcon(SenkoIconSize.large)
                    .foregroundStyle(SenkoColor.ember)
                Text(title).senkoType(.body)
                    .foregroundStyle(SenkoColor.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
