import SwiftUI

/// Asked before a page opens with the user's own browser data (its cookies and
/// sign-ins): from a page a command opened, from a chat page that tried to leave
/// for the web, and from a saved web app. The address is shown as it is opened,
/// so the user approves what they see: the host in the title, the whole address
/// below it in monospaced, wrapping, left-to-right text, with anything outside
/// printable ASCII as its code (`⟨U+00E9⟩`), so nothing in it can hide, pad or
/// reorder the line.
struct OpenInBrowserConfirmation: View {
    let url: URL
    /// A saved web app hands the address to the system: Safari or the app for it.
    var opensOutside = false
    /// Set where the confirmation is not a SwiftUI presentation (a UIKit host closes it).
    var onCancel: (() -> Void)? = nil
    let onOpen: () -> Void
    @Environment(\.dismiss) private var dismiss
    /// "Open" answers only after this long on screen, so a tap meant for the page
    /// under the sheet cannot land on it.
    static let armDelay: Duration = .milliseconds(500)
    @State private var armed = false

    /// The host as the title shows it (the whole address when there is none).
    static func shownHost(_ url: URL) -> String { TerminalPrefill.displayed(url.host ?? url.absoluteString) }
    static func shownAddress(_ url: URL) -> String { TerminalPrefill.displayed(url.absoluteString) }
    static func title(_ url: URL) -> String { AppLocalized("Open \(shownHost(url)) in browser?") }
    static func message(opensOutside: Bool) -> String {
        opensOutside ? AppLocalized("It opens in Safari or in the app for this address. Check the address first.")
            : AppLocalized("It opens with your browser's cookies and sign-ins. Check the address first.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label { Text(verbatim: Self.title(url)).senkoType(.headline).foregroundStyle(SenkoColor.ink) }
                icon: { Image(systemName: "safari").foregroundStyle(SenkoColor.ember) }
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(verbatim: Self.shownAddress(url))
                    .senkoType(.headline, plain: true).monospaced()
                    .foregroundStyle(SenkoColor.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(12)
            }
            // Expose the whole selectable address as one element, including text below the fold.
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: Self.shownAddress(url)))
            .accessibilityIdentifier("open-in-browser-address")
            .frame(maxHeight: 160)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .environment(\.layoutDirection, .leftToRight)
            Text(Self.message(opensOutside: opensOutside))
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button { if let onCancel { onCancel() } else { dismiss() } } label: {
                    Label(AppLocalized("Cancel"), systemImage: "xmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("open-in-browser-cancel")
                // The primary kind pairs `onEmber` with ember, so the label reads in both modes.
                Button { onOpen() } label: {
                    Label(AppLocalized("Open"), systemImage: "safari").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .disabled(!armed)
                .accessibilityIdentifier("open-in-browser-open")
            }
            .labelStyle(.titleAndIcon)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SenkoColor.paper)
        .presentationDetents([.medium, .large])
        .task {
            try? await Task.sleep(for: Self.armDelay)
            armed = true
        }
    }
}

/// Small notes under a preview's bar: a website the page tried to go to by
/// itself (stopped, not asked about) and pages a command asked for that were
/// not opened. Plain text, no action.
struct PreviewBarNotes: View {
    let blockedHost: String?
    var droppedPages = 0

    static func blockedNote(_ host: String) -> String { AppLocalized("A page tried to open \(host)") }

    var body: some View {
        let notes = [blockedHost.map(Self.blockedNote), PrivatePreviewStrip.droppedNote(droppedPages)].compactMap { $0 }
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(notes, id: \.self) { Text(verbatim: $0) }
            }
            .senkoType(.footnote)
            .foregroundStyle(SenkoColor.secondary)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityIdentifier("preview-bar-notes")
        }
    }
}

/// Where the confirmation flow is: asking about an address, holding the
/// confirmed one until the confirmation has gone, or showing the page. A new
/// request while it asks or holds is dropped, never swapped in; once the page
/// is presented the flow takes requests again.
struct OpenInBrowserFlowState: Equatable {
    var asking: URL?
    private(set) var pending: URL?
    var opened: URL?

    var isBusy: Bool { asking != nil || pending != nil }

    /// Starts asking about `url`, unless already busy.
    @discardableResult
    mutating func receive(_ url: URL) -> Bool {
        guard !isBusy else { return false }
        asking = url
        return true
    }

    /// "Open": the address waits until the confirmation has gone.
    mutating func confirm() {
        pending = asking
        asking = nil
    }

    /// The confirmation has gone (opened, cancelled or swiped away): a
    /// confirmed address is shown now, so it never races the dismissal.
    /// Returns the address opened, nil when the user cancelled or swiped it away.
    @discardableResult
    mutating func confirmationDismissed() -> URL? {
        asking = nil
        let confirmed = pending
        if let confirmed { opened = confirmed }
        pending = nil
        return confirmed
    }
}

/// The confirmation, then the page with the browser's data and its address in
/// the bar (`SenkoLinkPreviewView(showsAddress:)`), presented from any view.
/// `request` is the address to ask about; a new request while one is showing
/// is dropped, never swapped in. The page is presented from the confirmation's
/// dismissal, not after a delay.
struct OpenInBrowserFlow: ViewModifier {
    @Binding var request: URL?
    let browserPool: BrowserTabPool?
    /// Opens the address another way instead of the in-app page (a saved web app hands it to the system).
    var open: ((URL) -> Void)? = nil
    /// The user cancelled (or swiped the confirmation away).
    var onCancel: (() -> Void)? = nil
    @State private var flow = OpenInBrowserFlowState()

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                guard let new else { return }
                request = nil
                flow.receive(new)
            }
            .sheet(item: $flow.asking, onDismiss: {
                guard let url = flow.confirmationDismissed() else { onCancel?(); return }
                if let open { flow.opened = nil; open(url) }
            }) { url in
                OpenInBrowserConfirmation(url: url) { flow.confirm() }
            }
            .sheet(item: $flow.opened) { url in
                SenkoLinkPreviewView(url: url, browserPool: browserPool, showsAddress: true)
            }
    }
}

extension View {
    func openInBrowserFlow(_ request: Binding<URL?>, browserPool: BrowserTabPool? = nil, open: ((URL) -> Void)? = nil,
                           onCancel: (() -> Void)? = nil) -> some View {
        modifier(OpenInBrowserFlow(request: request, browserPool: browserPool, open: open, onCancel: onCancel))
    }
}
