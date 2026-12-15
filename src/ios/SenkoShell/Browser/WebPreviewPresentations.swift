import SwiftUI
import UIKit
import WebKit

// style: exception (System alerts, menus and lists: the preview's system More menu, shared by its bars)
struct WebPreviewMoreMenu: View {
    let url: URL
    @ObservedObject var holder: WebViewHolder
    let allowOpenInSafari: Bool
    @Binding var desktopMode: Bool
    @Binding var showShareSheet: Bool
    var onExpand: (() -> Void)? = nil
    var onCollapse: (() -> Void)? = nil
    var onAddToHomeScreen: (() -> Void)? = nil
    /// Publishing for the page's folder; nil where there is nothing to publish (a web link).
    var publish: PublishFromPreview? = nil

    var body: some View {
        Menu {
            if holder.isLoading { item("Stop", "xmark", holder.stopLoading) }
            else { item("Reload", "arrow.clockwise", holder.reload) }
            if let onExpand { item("Fullscreen", "arrow.up.left.and.arrow.down.right", onExpand) }
            if let onCollapse { item("Exit Fullscreen", "arrow.down.right.and.arrow.up.left", onCollapse) }
            if let onAddToHomeScreen { item("Add to Home Screen", "plus.app", onAddToHomeScreen) }
            if let publish { PublishMenuItems(model: publish) { holder.currentPage.isEmpty ? url.absoluteString : holder.currentPage } }
            if desktopMode {
                item("Request Mobile Site", "iphone") { desktopMode = false; holder.setDesktopMode(false) }
            } else {
                item("Request Desktop Site", "desktopcomputer") { desktopMode = true; holder.setDesktopMode(true) }
            }
            if allowOpenInSafari { item("Open in Safari", "safari") { UIApplication.shared.open(url) } }
            item("Print", "printer", holder.printPage)
            item("Share", "square.and.arrow.up") { showShareSheet = true }
            item("Copy Link", "doc.on.doc") { UIPasteboard.general.string = url.absoluteString }
        } label: { PreviewMoreIcon() }
    }

    private func item(_ title: String.LocalizationValue, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(AppLocalized(title), systemImage: symbol) }
    }
}

struct SenkoLinkPreviewView: View {
    let url: URL
    let browserPool: BrowserTabPool?
    var onExpand: ((WebViewHolder) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var layoutDirection
    @StateObject private var holder: WebViewHolder
    @State private var showShareSheet = false
    @State private var desktopMode = false
    /// The page's current address, to confirm before it opens with the user's own data.
    @State private var browserRequest: URL?
    /// A guest record opened it: it loads apart from the browser's data (`WebViewHolder.isPrivate`).
    let privateData: Bool
    /// The bar shows the page's host, never a title the page sets.
    let showsAddress: Bool
    /// The chat or terminal whose record opened it, for the "not opened" note.
    let recordScope: String?

    /// `allowsOtherApps`: the user opened this page by tapping a link (not a page the agent opened).
    /// `showsAddress`: opened after "Open … in browser?", so the bar names where the user is.
    init(url: URL, browserPool: BrowserTabPool?, onExpand: ((WebViewHolder) -> Void)? = nil, allowsOtherApps: Bool = false,
         privateData: Bool = false, showsAddress: Bool = false, recordScope: String? = nil) {
        self.url = url; self.browserPool = browserPool; self.onExpand = onExpand
        self.privateData = privateData; self.showsAddress = showsAddress || privateData; self.recordScope = recordScope
        _holder = StateObject(wrappedValue: WebViewHolder(url: url, localFile: false, allowsOtherApps: allowsOtherApps,
                                                          privateData: privateData))
    }

    /// The address shown: where the page is now, else where it started.
    private var shownAddress: URL { URL(string: holder.currentURL).flatMap { $0.host == nil ? nil : $0 } ?? url }

    private var title: String {
        if showsAddress { return OpenInBrowserConfirmation.shownHost(shownAddress) }
        return holder.pageTitle.isEmpty ? (url.host ?? url.absoluteString) : holder.pageTitle
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ReusableWebView(webView: holder.webView)
                    .background(WebViewDismissArbiterGate(webView: holder.webView).frame(width: 0, height: 0))
                if let error = holder.loadError { WebLoadErrorOverlay(error: error, onRetry: holder.retryFailedLoad) }
            }
            .ignoresSafeArea(.keyboard)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            // Keeps the title centred on the Duo's outer display, where the bar has no leading item.
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 4) {
                        if showsAddress { Image(systemName: "globe").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary) }
                        Text(verbatim: title).senkoType(.headline).lineLimit(1).truncationMode(showsAddress ? .head : .middle)
                    }
                    .environment(\.layoutDirection, showsAddress ? .leftToRight : layoutDirection)
                    .accessibilityIdentifier(showsAddress ? "preview-address" : "preview-title")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { if holder.isPrivate { PrivatePreviewStrip(scope: recordScope) { browserRequest = holder.webView.url ?? url } } }
            .previewDetailBar(onClose: { dismiss() }) {
                SenkoArtifactPinButton(url: url, title: title, webView: holder.webView)
                WebPreviewMoreMenu(url: url, holder: holder, allowOpenInSafari: true,
                    desktopMode: $desktopMode, showShareSheet: $showShareSheet,
                    onExpand: onExpand.map { action in { action(holder) } })
            }
        }
        .ignoresSafeArea(.keyboard)
        .onAppear { holder.startIfNeeded() }
        .sheet(isPresented: $showShareSheet) { SenkoShareSheet(url: url) }
        .openInBrowserFlow($browserRequest, browserPool: browserPool)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .modifier(WideSheetSizingModifier())
    }
}

/// Under a recorded page's bar: says the page is kept apart from the browser,
/// and offers the same address in the browser with the user's data.
struct PrivatePreviewStrip: View {
    var scope: String? = nil
    let openInBrowser: () -> Void
    @ObservedObject private var broker = SenkoOpenURLBroker.shared

    /// "N more pages were not opened", when the same chat's or terminal's records asked for more.
    static func droppedNote(_ count: Int) -> String? {
        count > 0 ? AppLocalized("\(count) more pages were not opened") : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            if let note = Self.droppedNote(broker.droppedPageCount(scope)) {
                Text(verbatim: note)
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("private-preview-dropped")
            }
        }
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Label(AppLocalized("Private preview"), systemImage: "eye.slash")
                .senkoType(.footnote, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
                .accessibilityIdentifier("private-preview-marker")
            Spacer(minLength: 8)
            Button(action: openInBrowser) {
                Label(AppLocalized("Open in browser"), systemImage: "safari")
                    .senkoType(.footnote, emphasis: true)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .tint(SenkoColor.ember)
            .accessibilityIdentifier("private-preview-open-in-browser")
        }
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
        .senkoFit(.moderate)
        .padding(.horizontal, 16)
    }
}

struct SenkoSafariView: View {
    let shareURL: URL
    let isLocalFile: Bool
    let onCollapse: (() -> Void)?
    @StateObject private var holder: WebViewHolder
    @Environment(\.dismiss) private var dismiss
    @State private var showShareSheet = false

    /// `privateData`: the full-screen view of a page a record opened keeps it apart from the browser's data.
    init(url: URL, localFile: Bool, privateData: Bool = false, onCollapse: (() -> Void)? = nil) {
        shareURL = url; isLocalFile = localFile; self.onCollapse = onCollapse
        _holder = StateObject(wrappedValue: WebViewHolder(url: url, localFile: localFile, privateData: privateData))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ReusableWebView(webView: holder.webView)
                .ignoresSafeArea()
            if let error = holder.loadError { WebLoadErrorOverlay(error: error, onRetry: holder.retryFailedLoad) }
            if holder.isPrivate {
                // No bar here: the marker sits over the page's top corner.
                Label(AppLocalized("Private preview"), systemImage: "eye.slash")
                    // style: exception (Camera and media overlays: the marker drawn over the full-screen page)
                    .font(.footnote.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                    // style: exception (Camera and media overlays: white on glass over the page)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 16).padding(.top, 16)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("private-preview-marker")
            }
            if let host = holder.blockedHost {
                PreviewBarNotes(blockedHost: host)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 12) {
                SenkoArtifactPinButton(url: shareURL, title: holder.pageTitle, webView: holder.webView, overMedia: true)
                    .background(.ultraThinMaterial, in: Circle())
                Menu {
                    if let onCollapse {
                        Button(action: onCollapse) { Label(AppLocalized("Exit Fullscreen"), systemImage: "arrow.down.right.and.arrow.up.left") }
                    }
                    Button(action: holder.reloadCurrentPreview) { Label(AppLocalized("Reload"), systemImage: "arrow.clockwise") }
                    Button(action: holder.printPage) { Label(AppLocalized("Print"), systemImage: "printer") }
                    Button { showShareSheet = true } label: { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
                    Divider()
                    Button(role: .destructive) { dismiss() } label: { Label(AppLocalized("Close"), systemImage: "xmark") }
                } label: {
                    // style: exception (Camera and media overlays: the full-screen page's More button over the page)
                    Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold))
                        // style: exception (Camera and media overlays: white on glass over the page)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                        // style: exception (Camera and media overlays: the glass circle's light rim over the page)
                        .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                        // style: exception (Camera and media overlays: the button's shadow over the page)
                        .shadow(color: .black.opacity(0.2), radius: 20, y: 4).accessibilityLabel(Text(AppLocalized("More")))
                }
            }.padding(.trailing, 18).padding(.bottom, 18)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            holder.webView.scrollView.contentInsetAdjustmentBehavior = .never
            holder.webView.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            holder.startIfNeeded()
        }
        .onDisappear {
            holder.webView.scrollView.contentInsetAdjustmentBehavior = .automatic
            holder.webView.scrollView.automaticallyAdjustsScrollIndicatorInsets = true
        }
        .sheet(isPresented: $showShareSheet) { SenkoShareSheet(url: shareURL) }
        .openInBrowserFlow($holder.browserRequest, onCancel: { holder.promptCancelled() })
    }
}
