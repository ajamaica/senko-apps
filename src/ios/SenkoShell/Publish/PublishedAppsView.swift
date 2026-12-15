import SwiftUI
import UIKit

/// Settings › Published apps: every app the owner has on the web, with what can be done to each.
struct PublishedAppsView: View {
    @StateObject private var model: PublishedAppsModel
    @State private var showPlans = false

    @MainActor init() { self.init(model: PublishedAppsModel()) }

    /// A model made elsewhere (the debug gallery). It is built once, when the screen first appears.
    @MainActor init(model: @autoclosure @escaping () -> PublishedAppsModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        List {
            switch model.state {
            case .loading:
                Section {
                    HStack(spacing: SenkoSpace.s12) {
                        SenkoSpinner()
                        Text(AppLocalized("Loading…")).foregroundStyle(SenkoColor.secondary)
                    }.frame(minHeight: SenkoControl.hitArea)
                }.listRowBackground(SenkoColor.surface)
            case .unavailable:
                Section {
                    note(AppLocalized("Publishing is not available right now."), symbol: "wifi.exclamationmark")
                    Button { Task { await model.load() } } label: { Label(AppLocalized("Retry"), systemImage: "arrow.clockwise") }
                        .buttonStyle(.senko(.secondary, size: .compact))
                }.listRowBackground(SenkoColor.surface)
            case .noSubscription:
                Section { plans }.listRowBackground(SenkoColor.surface)
            case .loaded(let apps, let limit):
                if apps.isEmpty {
                    Section {
                        note(AppLocalized("Ask Senko to build an app, then publish it from its preview."), symbol: "globe")
                    }.listRowBackground(SenkoColor.surface)
                } else {
                    Section {
                        ForEach(apps, id: \.id) { app in
                            PublishedAppRow(app: app, busy: model.busy.contains(app.id), error: model.rowError[app.id], model: model)
                        }
                    } header: {
                        if limit > 0 { Text(AppLocalized("\(apps.count) of \(limit) apps")) }
                    }.listRowBackground(SenkoColor.surface)
                    if !model.canPublish { Section { plans }.listRowBackground(SenkoColor.surface) }
                }
            }
        }
        .senkoSettingsChrome().tint(SenkoColor.ember)
        .navigationTitle(AppLocalized("Published apps")).navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task { await model.load() }
        .sheet(isPresented: $showPlans, onDismiss: { Task { await model.load() } }) { SenkoSubscriptionSheet() }
        .accessibilityIdentifier("settings.publishedApps")
    }

    @ViewBuilder private var plans: some View {
        note(AppLocalized("Publishing needs a Senko subscription."), symbol: "lock")
        Button { showPlans = true } label: { Label(AppLocalized("See Senko plans"), systemImage: "arrow.forward") }
            .buttonStyle(.senko(.secondary, size: .compact, arrangement: .forward, fullWidth: false))
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
        }
        .frame(minHeight: SenkoControl.hitArea)
    }
}

private struct PublishedAppRow: View {
    let app: PublishedApp
    let busy: Bool
    let error: String?
    let model: PublishedAppsModel

    private var address: URL? { app.url.flatMap { URL(string: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s10) {
            HStack(alignment: .top, spacing: SenkoSpace.s8) {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text(app.name ?? app.id).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                        .lineLimit(2).truncationMode(.tail)
                    if let host = app.host {
                        Text(host).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if busy { SenkoSpinner(.small).frame(minHeight: SenkoIconSize.large) }
                SenkoBadge(verbatim: PublishedAppStatus.text(app.standing), tone: PublishedAppStatus.tone(app.standing))
                    .fixedSize()
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .senkoType(.caption).foregroundStyle(SenkoColor.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: SenkoSpace.s8) {
                if let address {
                    Button { UIApplication.shared.open(address) } label: { Label(AppLocalized("Open"), systemImage: "globe") }
                        .buttonStyle(.senko(.secondary, size: .compact))
                }
                Spacer(minLength: 0)
                more
            }
        }
        .padding(.vertical, SenkoSpace.s8)
        .disabled(busy)
        .accessibilityElement(children: .contain)
    }

    /// Everything else an owner can do with the app. A taken-down app cannot be changed by its
    /// owner; its address can still be copied and shared.
    @ViewBuilder private var more: some View {
        if address != nil || app.standing != .takenDown {
            Menu {
                if let address {
                    Button { UIPasteboard.general.string = address.absoluteString } label: { Label(AppLocalized("Copy link"), systemImage: "link") }
                    ShareLink(item: address) { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
                }
                if app.standing != .takenDown {
                    Section {
                        if app.standing == .live {
                            Button { Task { await model.pause(app.id) } } label: { Label(AppLocalized("Pause"), systemImage: "pause") }
                        } else {
                            Button { Task { await model.resume(app.id) } } label: { Label(AppLocalized("Resume"), systemImage: "play") }
                        }
                        Button(role: .destructive) { Task { await model.delete(app.id) } } label: { Label(AppLocalized("Delete"), systemImage: "trash") }
                    }
                }
            } label: {
                SenkoCircleLabel(symbol: "ellipsis")
            }
            .accessibilityLabel(AppLocalized("More"))
            .accessibilityIdentifier("publishedApp.more.\(app.id)")
        }
    }
}
