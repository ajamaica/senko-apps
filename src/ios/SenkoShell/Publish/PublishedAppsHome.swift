import SwiftUI
import UIKit

/// Home's "On the web": the owner's published apps, shown only when there are some. A row opens
/// the app; everything else about an app is in Published apps, behind "View all".
struct SenkoHomePublishedApps: View {
    @ObservedObject var store: PublishedAppsHomeStore
    @State private var opened: Site?
    @State private var showingAll = false

    private static let shown = 3

    @MainActor init(store: PublishedAppsHomeStore = .shared) { self.store = store }

    private struct Site: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    var body: some View {
        // Always in the tree, so the refresh below runs when there is nothing to show yet.
        VStack(alignment: .leading, spacing: 0) {
            if !store.apps.isEmpty {
                Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
                SenkoSectionHeader(title: "On the web", actionID: "home.published.viewAll") { showingAll = true }
                VStack(spacing: SenkoSpace.s8) {
                    ForEach(store.apps.prefix(Self.shown), id: \.id) { app in row(app) }
                }
                .padding(.bottom, SenkoSpace.s14)
            }
        }
        .task { await store.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await store.refresh() }
        }
        .sheet(item: $opened) { site in SenkoLinkPreviewView(url: site.url, browserPool: nil) }
        .sheet(isPresented: $showingAll, onDismiss: { Task { await store.refresh(force: true) } }) { PublishedAppsSheet() }
    }

    @ViewBuilder private func row(_ app: PublishedApp) -> some View {
        if let text = app.url, let url = URL(string: text) {
            let live = app.standing == .live
            Button { opened = Site(url: url) } label: {
                HStack(spacing: SenkoSpace.s12) {
                    SenkoRowGlyph("globe", width: .circle, square: true)
                        .foregroundStyle(live ? SenkoColor.ember : SenkoColor.secondary)
                        .background(SenkoColor.paper, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                        Text(app.name ?? app.host ?? text).senkoType(.body, emphasis: true)
                            .foregroundStyle(SenkoColor.ink).lineLimit(1)
                        Text(app.host ?? text).senkoType(.caption)
                            .foregroundStyle(SenkoColor.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !live {
                        Text(PublishedAppStatus.text(app.standing)).senkoType(.caption, emphasis: true)
                            .foregroundStyle(PublishedAppStatus.color(app.standing)).lineLimit(1)
                    }
                }
                .padding(.horizontal, SenkoSpace.s12).padding(.vertical, SenkoSpace.s8).frame(minHeight: 56)
                .senkoCard(large: true)
                .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
            }
            .buttonStyle(SenkoEntryButtonStyle())
            .accessibilityIdentifier("home.published.\(app.id)")
            .contextMenu {
                Button { UIApplication.shared.open(url) } label: { Label(AppLocalized("Open in browser"), systemImage: "safari") }
                Button { UIPasteboard.general.string = text } label: { Label(AppLocalized("Copy link"), systemImage: "link") }
                ShareLink(item: url) { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
            }
        }
    }
}

/// How an app's standing reads, in the list and on Home.
enum PublishedAppStatus {
    static func text(_ standing: PublishedApp.Standing) -> String {
        switch standing {
        case .live: return AppLocalized("Live (published app)")
        case .paused: return AppLocalized("Paused (published app)")
        case .pausedPlanEnded: return AppLocalized("Paused: plan ended")
        case .takenDown: return AppLocalized("Taken down")
        }
    }

    /// The badge tone rule: live is active (ember), a plan that ended needs attention (warning), taken down failed
    /// (error), paused is neutral.
    static func tone(_ standing: PublishedApp.Standing) -> SenkoBadge.Tone {
        switch standing {
        case .live: return .ember
        case .paused: return .neutral
        case .pausedPlanEnded: return .warning
        case .takenDown: return .error
        }
    }

    /// The tone's colour, for a status written as text (Home's rows).
    static func color(_ standing: PublishedApp.Standing) -> Color {
        switch tone(standing) {
        case .ember: return SenkoColor.ember
        case .warning: return SenkoColor.warning
        case .error: return SenkoColor.error
        case .success: return SenkoColor.success
        case .neutral: return SenkoColor.secondary
        }
    }
}

/// Published apps opened from Home. Close is an ✕; on iPhone Duo's outer display it moves to the side rail.
struct PublishedAppsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sideRail = WindowMetrics.hasSideRail()
    private let model: (() -> PublishedAppsModel)?

    init() { model = nil }

    /// A model made elsewhere (the debug gallery).
    init(model: @escaping () -> PublishedAppsModel) { self.model = model }

    var body: some View {
        NavigationStack {
            Group {
                if let model { PublishedAppsView(model: model()) } else { PublishedAppsView() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !sideRail { closeButton }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { closeButton }
            .tracksSideRail($sideRail)
        }.tint(SenkoColor.ember)
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel(AppLocalized("Close"))
    }
}

