import SwiftUI
import UIKit

/// The interactive terminal screen: a login shell in the device environment,
/// with the key bar above the keyboard and a menu for files, the device
/// environment and clearing the screen.
///
/// Callers present it inside a `NavigationStack`.
struct LinuxTerminalView: View {
    let showCloseButton: Bool
    /// The window this terminal can move to from its bar (iPad); nil for one that has no window of its own.
    private var windowRoute: SenkoAppWindowRoute?
    /// The name of a kept terminal, shown in place of "Terminal".
    private let title: String?
    /// Runs when the screen goes away (a kept terminal saves its output).
    private let onClose: (() -> Void)?

    @StateObject private var model: LinuxTerminalViewModel
    @Environment(\.dismiss) private var dismiss
    /// Height of the screen area (keyboard ignored) and of the part above the
    /// key bar that stays visible; the difference is what the keyboard covers.
    @State private var canvasHeight: CGFloat = 0
    @State private var visibleHeight: CGFloat = 0
    /// The "pasted as one line" note, shown for a few seconds after such a paste.
    /// The joined-paste note's text while it shows.
    @State private var joinedPasteNote: String?
    /// iPhone Duo's outer display (see `sideRailActions`).
    @State private var sideRail = WindowMetrics.hasSideRail()

    init(sessionId: String? = nil, showCloseButton: Bool = false, initCommand: String? = nil) {
        self.showCloseButton = showCloseButton
        title = nil
        onClose = nil
        _model = StateObject(wrappedValue: LinuxTerminalViewModel(sessionId: sessionId, initCommand: initCommand))
    }

    /// A kept terminal: the shell and the screen belong to `session`, so closing
    /// this view leaves both as they are and opening it again continues.
    init(session: TerminalSession, title: String, showCloseButton: Bool = false, onClose: (() -> Void)? = nil) {
        self.showCloseButton = showCloseButton
        self.title = title
        self.onClose = onClose
        _model = StateObject(wrappedValue: LinuxTerminalViewModel(
            sessionId: nil, initCommand: nil, runtime: session.screenRuntime, emulator: session.emulator,
            answersEmulator: false))
    }

    private var shownTitle: Text { title.map { Text(verbatim: $0) } ?? Text("Terminal") }

    var body: some View {
        screen
            .navigationTitle(shownTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(TerminalPalette.defaultBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar { toolbar }
            // Close and options move to the Duo's side rail on its outer display (see `sideRailActions`).
            .sideRailActions(sideRail) {
                if showCloseButton { closeButton }
                optionsMenu
            }
            .tracksSideRail($sideRail)
            .sheet(item: $model.activeSheet) { sheet in
                switch sheet {
                case .files:
                    NavigationStack { FileBrowserView() }
                case .environment:
                    NavigationStack {
                        RootfsManagementView()
                            .toolbar {
                                // In the Duo's side rail while it shows (see `sideRailActions`).
                                ToolbarItem(placement: .cancellationAction) {
                                    if !sideRail { environmentClose }
                                }
                                .sharedBackgroundVisibility(.hidden)
                            }
                            .sideRailActions(sideRail) { environmentClose }
                    }
                case .link:
                    sheet.previewView()
                }
            }
            .onAppear {
                SenkoOpenURLBroker.shared.terminalVisible = true
                model.startIfNeeded()
            }
            .onDisappear {
                SenkoOpenURLBroker.shared.terminalVisible = false
                model.cancelStartup()
                onClose?()
            }
            .onReceive(SenkoOpenURLBroker.shared.$pendingOffer.dropFirst()) { model.handleOfferedURL($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                model.keyboardWillShow()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                model.keyboardWillHide()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                model.appDidBecomeActive()
            }
    }

    private var screen: some View {
        ZStack(alignment: .top) {
            Color(TerminalPalette.defaultBackground).ignoresSafeArea()

            // The grid ignores the keyboard, so showing it never resizes the
            // guest's window; the covered part becomes extra scroll room.
            VStack(spacing: 0) {
                TerminalCanvasView(
                    emulator: model.emulator,
                    onResize: { model.resize(cols: $0, rows: $1) },
                    onPaste: { model.paste(String(decoding: $0, as: UTF8.self)) },
                    onTap: { model.toggleKeyboard() },
                    onDoubleTap: { model.send(Data(TerminalKeyEncoder.tab)) },
                    bottomObstruction: max(0, canvasHeight - visibleHeight))
                    .keepsLeftToRight()
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { canvasHeight = $0 }
                Color.clear.frame(height: TerminalKeyboardAccessory.height)
            }
            .ignoresSafeArea(.keyboard)

            VStack(spacing: 0) {
                Color.clear
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { visibleHeight = $0 }
                TerminalKeyboardAccessory(
                    onInput: { model.send($0) },
                    applicationCursorKeys: { model.emulator.applicationCursorKeys },
                    ctrlActive: $model.ctrlActive,
                    keyboardActive: $model.keyboardActive,
                    softwareKeyboardVisible: model.softwareKeyboardVisible,
                    onPaste: { model.pastePasteboard() })
                    // Keys for a left-to-right terminal: ← → and the rest keep their places.
                    .keepsLeftToRight()
                    // Just above the bar, without changing the terminal's size.
                    .overlay(alignment: .top) {
                        TerminalJoinedPasteNote(text: $joinedPasteNote, restartKey: model.joinedPastes)
                            .alignmentGuide(.top) { $0[.bottom] }
                    }
                    .onChange(of: model.joinedPastes) { _, count in
                        if count > 0 { joinedPasteNote = LinuxTerminalViewModel.joinedPasteNote }
                    }
            }

            TerminalKeyCapture(
                focused: model.wantsKeyboardFocus,
                focusRequest: model.focusRequest,
                ctrlActive: model.ctrlActive,
                cursorKeyMode: { model.emulator.applicationCursorKeys },
                onInput: { model.send($0) },
                onPaste: { model.pastePasteboard() },
                onPasteText: { model.paste($0) },
                onCtrlConsumed: { model.ctrlActive = false })
                .frame(width: 1, height: 1)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .environment(\.colorScheme, .dark)
    }

    /// Chrome over the terminal stays dark in both appearances, like the
    /// screen under it.
    private func chromeLabel(_ symbol: String) -> some View {
        SenkoCircleLabel(symbol: symbol).environment(\.colorScheme, .dark)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if showCloseButton && !sideRail {
                if let windowRoute {
                    closeButton.opensInWindow(windowRoute).environment(\.colorScheme, .dark)
                } else {
                    closeButton
                }
            }
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .principal) {
            shownTitle
                .lineLimit(1)
                .senkoType(.headline)
                .foregroundStyle(SenkoColor.ink)
                .environment(\.colorScheme, .dark)
                .accessibilityAddTraits(.isHeader)
        }
        ToolbarItem(placement: .primaryAction) {
            if !sideRail { optionsMenu }
        }
        .sharedBackgroundVisibility(.hidden)
    }

    private var optionsMenu: some View {
        Menu {
            Button { model.activeSheet = .files } label: { Label("Browse files", systemImage: "folder") }
            Button { model.activeSheet = .environment } label: { Label("Device environment", systemImage: "shippingbox") }
            Button { model.clearScreen() } label: { Label("Clear screen", systemImage: "eraser") }
        } label: {
            chromeLabel("ellipsis")
        }
        .buttonStyle(.plain)
        .tint(SenkoColor.ember)
        .accessibilityLabel(Text("Terminal options"))
    }

    /// The Device environment sheet's ✕.
    private var environmentClose: some View {
        Button { model.activeSheet = nil } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel(Text("Close"))
    }

    func window(_ route: SenkoAppWindowRoute?) -> Self {
        var copy = self
        copy.windowRoute = route
        return copy
    }

    private var closeButton: some View {
        Button { dismiss() } label: { chromeLabel("xmark") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel(Text("Close terminal"))
    }
}

/// Shown above the key bar for 4 seconds after a paste was joined into one line (see `LinuxTerminalViewModel.paste`):
/// the in-place passing note.
struct TerminalJoinedPasteNote: View {
    @Binding var text: String?
    var restartKey: Int = 0

    var body: some View {
        SenkoInPlacePassingNote(text: $text, systemImage: "doc.on.clipboard", duration: .seconds(4),
                                identifier: "terminal-joined-paste-note", restartKey: restartKey)
    }
}
