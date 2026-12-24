import CoreLocation
import MapKit
import SwiftUI

struct AutomationsView: View {
    @ObservedObject private var store = AutomationStore.shared
    @State private var webhooks = WebhookEditorModel()
    @State private var orphans: [RemoteWebhook] = []
    @State private var adopted: SenkoAutomation?

    private var subscribed: Bool { WebhookEditorModel.isSubscriber(SenkoPurchases.shared.account) }

    var body: some View {
        List {
            Section {
                ForEach(store.automations) { automation in
                    NavigationLink { AutomationEditorView(automation: automation) } label: {
                        SenkoSettingsRowLabel(verbatim: automation.name, detail: Self.summary(automation),
                                              symbol: symbol(automation))
                    }
                }
                NavigationLink { AutomationEditorView(automation: SenkoAutomation()) } label: {
                    SenkoSettingsRowLabel(title: "New automation", symbol: "plus")
                }
            } footer: {
                Text("Senko runs these on its own and sends you the result.")
            }.listRowBackground(SenkoColor.surface)

            WebhookOrphansSection(model: webhooks, orphans: $orphans) { adopted = $0 }

            Section {
                Label("Time of Day: runs at the time you pick.", systemImage: "clock")
                Label("Notification: runs when a chosen app sends one. Pass Notification as Event Details.", systemImage: "bell")
                Link(destination: URL(string: "shortcuts://")!) {
                    Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                }
            } header: {
                Text("Run from Shortcuts")
            } footer: {
                Text("Add a trigger to a shortcut, then add the Run Automation action. Event details go to your AI provider. Senko treats them as information and asks you before acting on anything inside them.")
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome().tint(SenkoColor.ember)
        .senkoNavigationTitle(Text("Automations"))
        .navigationDestination(isPresented: Binding(get: { adopted != nil }, set: { if !$0 { adopted = nil } })) {
            if let adopted { AutomationEditorView(automation: adopted) }
        }
        // Every appearance: the account may have changed since the last one.
        .task { await SenkoPurchases.shared.load() }
        .task(id: subscribed) { orphans = await webhooks.orphans() }
    }

    private func symbol(_ automation: SenkoAutomation) -> String {
        if automation.webhook != nil { return "link" }
        return automation.place == nil ? "bolt" : "mappin.and.ellipse"
    }

    static func summary(_ automation: SenkoAutomation) -> String {
        guard automation.hasPrompt else { return AppLocalized("Needs a prompt") }
        guard automation.enabled else { return String(localized: "Off") }
        if automation.webhook != nil { return AppLocalized("From a webhook") }
        guard let place = automation.place else { return String(localized: "From Shortcuts") }
        return place.event == .arrive ? String(localized: "When you arrive at \(place.name)") : String(localized: "When you leave \(place.name)")
    }
}

struct AutomationEditorView: View {
    @ObservedObject private var store = AutomationStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft: SenkoAutomation
    @State private var address = ""
    @State private var locating = false
    @State private var placeError: String?
    @State private var confirmDelete = false
    /// iPhone Duo's side rail: Save / Done sits in the rail under the sheet's (or Settings') ✕.
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var pendingPlace = false
    @State private var showsScheduleStep = false
    @State private var event: SenkoAutomation.PlaceEvent
    @State private var webhooks = WebhookEditorModel()
    @State private var wantsWebhook: Bool
    /// Which switch asked to drop a saved URL, while that is being confirmed.
    @State private var removal: Removal?
    private enum Removal { case webhookOff, place }
    private var savedWebhook: SenkoAutomation.Webhook? { store.automation(id: draft.id)?.webhook }
    private var subscribed: Bool { WebhookEditorModel.isSubscriber(SenkoPurchases.shared.account) }
    private var isSaved: Bool { store.automation(id: draft.id) != nil }
    private var showsPlace: Bool { draft.place != nil || pendingPlace }

    init(automation: SenkoAutomation) {
        _draft = State(initialValue: automation)
        _event = State(initialValue: automation.place?.event ?? .arrive)
        _wantsWebhook = State(initialValue: automation.webhook != nil)
    }

    var body: some View {
        List {
            if showsScheduleStep {
                Section {
                    Link(destination: URL(string: "shortcuts://")!) {
                        Label("Open Shortcuts", systemImage: "clock")
                    }
                } header: {
                    Text("Run it on a schedule")
                } footer: {
                    Text("In Shortcuts, add a Time of Day automation that runs this.")
                }.listRowBackground(SenkoColor.surface)
            }

            Section {
                TextField("Name", text: $draft.name)
                TextField("What should Senko do?", text: $draft.prompt, axis: .vertical).lineLimit(3...8)
                Toggle("On", isOn: $draft.enabled)
            }
            // Saved already: read-only while the schedule step shows, so no edit is left unsaved.
            .disabled(showsScheduleStep)
            .listRowBackground(SenkoColor.surface)

            Section {
                Toggle("Run at a place", isOn: Binding(get: { showsPlace }, set: { setPlace($0) }))
                    .disabled(webhooks.working)
                if showsPlace { placeRows }
            } footer: {
                Text("Leave this off to run from a Shortcuts trigger, like a time of day or a notification.")
            }
            .disabled(showsScheduleStep)
            .listRowBackground(SenkoColor.surface)

            if !showsScheduleStep {
                WebhookSection(model: webhooks, automation: store.automation(id: draft.id), subscribed: subscribed,
                               isOn: Binding(get: { wantsWebhook }, set: { setWebhook($0) }))
            }

            if isSaved, !showsScheduleStep {
                Section {
                    Button { runNow() } label: { SenkoSettingsRowLabel(title: "Run now", symbol: "play", color: SenkoColor.ember) }.disabled(!canSave)
                    Button(role: .destructive) { confirmDelete = true } label: {
                        SenkoSettingsRowLabel(title: "Delete automation", symbol: "trash", color: SenkoColor.error)
                    }
                }.listRowBackground(SenkoColor.surface)
            }

            if let runs = store.automation(id: draft.id)?.runs, !runs.isEmpty {
                Section("Recent runs") {
                    ForEach(runs.prefix(5)) { run in
                        Label(run.firedAt.formatted(date: .abbreviated, time: .shortened), systemImage: runIcon(run))
                    }
                }.listRowBackground(SenkoColor.surface)
            }
        }
        .senkoSettingsChrome().tint(SenkoColor.ember)
        .senkoNavigationTitle(Text(isSaved ? draft.name : String(localized: "New automation")))
        .toolbar {
            if !sideRail {
                ToolbarItem(placement: .confirmationAction) { confirmButton }
            }
        }
        // One rail item down: the ✕ of the sheet that holds this editor keeps the first slot.
        .sideRailActions(sideRail, topInset: SenkoControl.hitArea + 12) {
            confirmButton.labelStyle(.iconOnly).sideRailCircle()
        }
        .tracksSideRail($sideRail)
        .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { if await webhooks.delete(draft) { dismiss() } }
            }
        }
        .confirmationDialog("Remove this webhook URL?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { removal in
            Button(role: .destructive) { drop(for: removal) } label: { Label("Remove URL", systemImage: "trash") }
        } message: { _ in
            Text("The current URL will stop working. Services that use it must be updated.")
        }
        .task { await SenkoPurchases.shared.load() }
        .task(id: subscribed) {
            await webhooks.syncPending()
            await webhooks.loadEvents(for: draft)
        }
        .onChange(of: savedWebhook?.id) { Task { await webhooks.loadEvents(for: draft) } }
    }

    private func setPlace(_ on: Bool) {
        if on, wantsWebhook, savedWebhook != nil { removal = .place; return }
        pendingPlace = on
        if on { wantsWebhook = false } else { draft.place = nil; address = ""; placeError = nil }
    }

    private func setWebhook(_ on: Bool) {
        if !on, savedWebhook != nil { removal = .webhookOff; return }
        wantsWebhook = on
        if on { pendingPlace = false; draft.place = nil; address = ""; placeError = nil }
    }

    /// The URL itself is removed on Save.
    private func drop(for removal: Removal) {
        wantsWebhook = false
        if removal == .place { pendingPlace = true }
    }

    @ViewBuilder private var confirmButton: some View {
        if showsScheduleStep {
            Button { dismiss() } label: { Label("Done", systemImage: "checkmark") }
        } else {
            Button { saveAndFinish() } label: { Label("Save", systemImage: "checkmark") }.disabled(!canSave)
        }
    }

    private func runIcon(_ run: SenkoAutomation.Run) -> String {
        guard let ok = run.ok else { return "clock" }
        return ok ? "checkmark.circle" : "exclamationmark.circle"
    }

    /// Without a subscription there is no URL to create.
    private var canSave: Bool {
        draft.canSave && (!pendingPlace || draft.place != nil) && !webhooks.working
            && (!wantsWebhook || subscribed || savedWebhook != nil)
    }

    @ViewBuilder private var placeRows: some View {
        Picker("When", selection: eventBinding) {
            Label("Arrive", systemImage: "arrow.down.to.line").tag(SenkoAutomation.PlaceEvent.arrive)
            Label("Leave", systemImage: "arrow.up.to.line").tag(SenkoAutomation.PlaceEvent.leave)
        }
        HStack {
            TextField("Address or place", text: $address).onSubmit(findAddress).submitLabel(.search)
            Button { findAddress() } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).accessibilityLabel("Find place").disabled(locating || address.isEmpty)
        }
        Button { useCurrentLocation() } label: { Label("Use current location", systemImage: "location") }.disabled(locating)
        if let placeError { Label(placeError, systemImage: "exclamationmark.circle").senkoType(.footnote).foregroundStyle(SenkoColor.error) }
        if let place = draft.place {
            TextField("Place name", text: Binding(get: { place.name }, set: { draft.place?.name = $0 }))
            Picker("Radius", selection: Binding(get: { place.radius }, set: { draft.place?.radius = $0 })) {
                ForEach([100.0, 200, 500, 1000], id: \.self) { Text(Measurement(value: $0, unit: UnitLength.meters).formatted()).tag($0) }
            }
            placeMap(place).frame(height: 160).listRowInsets(EdgeInsets())
            if CLLocationManager().authorizationStatus != .authorizedAlways {
                Button { allowAlways() } label: { Label("Allow location all the time", systemImage: "location.circle") }
                Text("Without this, Senko only notices a place while it's open.").senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
        }
    }

    private var eventBinding: Binding<SenkoAutomation.PlaceEvent> {
        Binding(get: { event }, set: { event = $0; draft.place?.event = $0 })
    }

    private func placeMap(_ place: SenkoAutomation.Place) -> some View {
        let center = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        return Map(position: .constant(.region(MKCoordinateRegion(center: center, latitudinalMeters: place.radius * 4, longitudinalMeters: place.radius * 4)))) {
            MapCircle(center: center, radius: place.radius).foregroundStyle(SenkoColor.ember.opacity(0.2)).stroke(SenkoColor.ember, lineWidth: SenkoBorder.regular)
            Marker(place.name, coordinate: center).tint(SenkoColor.ember)
        }.allowsHitTesting(false).accessibilityLabel(place.name)
    }

    /// A lookup can finish after the place switch was turned off again; its answer is then dropped.
    private var awaitsPlace: Bool { showsPlace && !wantsWebhook }

    private func set(name: String, at coordinate: CLLocationCoordinate2D) {
        guard awaitsPlace else { return }
        let radius = draft.place?.radius ?? 200
        draft.place = .init(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude, radius: radius, event: event)
        placeError = nil
        pendingPlace = false
    }

    private func findAddress() {
        let query = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let request = MKGeocodingRequest(addressString: query) else { return }
        locating = true
        Task { @MainActor in
            defer { locating = false }
            if let item = try? await request.mapItems.first {
                set(name: item.name ?? query, at: item.location.coordinate)
            } else if awaitsPlace {
                placeError = String(localized: "Couldn't find that place.")
            }
        }
    }

    private func useCurrentLocation() {
        PlaceMonitor.shared.requestAccess()
        locating = true
        Task { @MainActor in
            defer { locating = false }
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if let location = update.location {
                        set(name: String(localized: "This place"), at: location.coordinate)
                        return
                    }
                    if update.authorizationDenied { break }
                }
            } catch {}
            guard awaitsPlace else { return }
            placeError = String(localized: "Couldn't get your location. Check Location access in Settings.")
        }
    }

    private func allowAlways() {
        if CLLocationManager().authorizationStatus == .notDetermined {
            PlaceMonitor.shared.requestAccess()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

    private func save() async -> SenkoAutomation? {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let saved = await webhooks.save(draft, wantsWebhook: wantsWebhook) else { return nil }
        draft.webhook = saved.webhook
        return saved
    }

    /// A new automation with no trigger of its own runs from Shortcuts, so its first save offers that step before
    /// closing. A new webhook keeps the editor open so its URL can be copied.
    private func saveAndFinish() {
        let isNew = !isSaved
        let hadWebhook = savedWebhook != nil
        Task {
            guard let saved = await save() else { return }
            if saved.webhook != nil, !hadWebhook { return }
            if isNew, saved.place == nil { showsScheduleStep = true } else { dismiss() }
        }
    }

    private func runNow() {
        Task {
            guard let automation = await save() else { return }
            AutomationRunner.start(automation, event: nil, source: "manual")
        }
    }
}
