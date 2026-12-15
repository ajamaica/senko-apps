import MapKit
import SwiftUI

struct LoadedMapRoute: Identifiable {
    let id: String
    let file: RouteFile
    let coordinates: [CLLocationCoordinate2D]
}

@MainActor @Observable
final class ChatMapModel {
    let block: MapBlock
    private let sessionId: String?
    private(set) var routes: [LoadedMapRoute] = []
    private(set) var missingRoutes = false
    var selectedRoute = 0

    init(block: MapBlock, sessionId: String? = nil) {
        self.block = block
        self.sessionId = sessionId
    }

    func load() async {
        let refs = block.routes
        let session = sessionId
        let loaded = await Task.detached(priority: .userInitiated) {
            refs.compactMap { ref -> LoadedMapRoute? in
                guard let file = MapRouteStore.read(ref: ref, sessionId: session) else { return nil }
                return LoadedMapRoute(id: ref, file: file, coordinates: Polyline6.decode(file.polyline))
            }
        }.value
        routes = loaded
        missingRoutes = loaded.count < refs.count
    }

    var summary: String? {
        guard routes.indices.contains(selectedRoute) else { return nil }
        let f = routes[selectedRoute].file
        let distance = Measurement(value: Double(f.distanceM), unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        let time = Duration.seconds(f.durationS).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        return "\(distance) · \(time) · \(f.mode.capitalized)"
    }

    var initialPosition: MapCameraPosition {
        if let c = block.camera {
            return .region(MKCoordinateRegion(center: .init(latitude: c.lat, longitude: c.lon),
                                              latitudinalMeters: c.spanM, longitudinalMeters: c.spanM))
        }
        return .automatic
    }
}

struct ChatMapContent: MapContent {
    let model: ChatMapModel
    var body: some MapContent {
        ForEach(Array(model.routes.enumerated()), id: \.element.id) { index, route in
            MapPolyline(coordinates: route.coordinates)
                // style: exception (Document and canvas content: route lines drawn on the map)
                .stroke(index == model.selectedRoute ? SenkoColor.ember : Color.gray.opacity(0.5),
                        lineWidth: index == model.selectedRoute ? 5 : 3)
        }
        ForEach(Array(model.block.pins.enumerated()), id: \.offset) { _, pin in
            Marker(pin.title, systemImage: pin.symbol ?? "mappin",
                   coordinate: .init(latitude: pin.lat, longitude: pin.lon))
        }
    }
}

private func chatMapStyle(_ style: String) -> MapStyle {
    switch style {
    case "satellite": return .imagery
    case "hybrid": return .hybrid
    default: return .standard
    }
}

struct ChatMapCardView: View {
    let model: ChatMapModel
    /// Presents the full-screen map. Wired by `MapAttachment` to a UIKit presenter,
    /// because this view is hosted inside a text view with no SwiftUI presentation context.
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Map(initialPosition: model.initialPosition, interactionModes: []) { ChatMapContent(model: model) }
                .mapStyle(chatMapStyle(model.block.style))
                .allowsHitTesting(false)
            HStack {
                Text(model.summary ?? (model.missingRoutes ? String(localized: "Route unavailable") : ""))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary)
            }
            .padding(.horizontal, 10).frame(height: 28)
        }
        .chatRichCardSurface()
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(model.summary.map { String(localized: "Map") + ", " + $0 } ?? String(localized: "Map"))
        .task { await model.load() }
    }
}

struct ChatMapFullScreenView: View {
    @Bindable var model: ChatMapModel
    @State private var style: String
    @State private var lookAround: MKLookAroundScene?
    @State private var showSteps = false

    init(model: ChatMapModel) {
        self.model = model
        _style = State(initialValue: model.block.style)
    }

    var body: some View {
        NavigationStack {
            Map(initialPosition: model.initialPosition) {
                ChatMapContent(model: model)
                UserAnnotation()
            }
            .mapStyle(chatMapStyle(style))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .overlay(alignment: .bottomLeading) {
                if let lookAround {
                    LookAroundPreview(initialScene: lookAround)
                        .frame(width: 180, height: 120).clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md)).padding()
                }
            }
            .safeAreaInset(edge: .bottom) { controls }
            .navigationBarTitleDisplayMode(.inline)
            .richCardDetailBar {
                Menu {
                    Picker("Map style", selection: $style) {
                        Text("Standard").tag("standard"); Text("Satellite").tag("satellite"); Text("Hybrid").tag("hybrid")
                    }
                    Button("Open in Apple Maps", systemImage: "map") { openInAppleMaps() }
                    if let url = googleMapsURL(), UIApplication.shared.canOpenURL(URL(string: "comgooglemaps://")!) {
                        Button("Open in Google Maps", systemImage: "arrow.up.forward.square") { UIApplication.shared.open(url) }
                    }
                } label: { Label(AppLocalized("More"), systemImage: "ellipsis") }
            }
            .sheet(isPresented: $showSteps) { stepsList.presentationDetents([.medium, .large]) }
            .task {
                // Opened before the card finished loading: load here so routes, summary and Steps appear.
                if model.routes.isEmpty, !model.block.routes.isEmpty { await model.load() }
                guard let target = model.routes.first?.file.to ?? model.block.pins.first else { return }
                lookAround = try? await MKLookAroundSceneRequest(coordinate: .init(latitude: target.lat, longitude: target.lon)).scene
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if !model.routes.isEmpty {
            VStack(spacing: 8) {
                if model.routes.count > 1 {
                    Picker("Route", selection: $model.selectedRoute) {
                        ForEach(model.routes.indices, id: \.self) { Text("Route \($0 + 1)").tag($0) }
                    }.pickerStyle(.segmented)
                }
                HStack {
                    Text(model.summary ?? "").senkoType(.body)
                    Spacer()
                    Button { showSteps = true } label: { Label("Steps", systemImage: "list.bullet") }
                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                }
            }
            .padding().background(.regularMaterial)
        }
    }

    private var stepsList: some View {
        List(Array((model.routes[safe: model.selectedRoute]?.file.steps ?? []).enumerated()), id: \.offset) { _, step in
            VStack(alignment: .leading) {
                Text(step.instruction)
                Text(Measurement(value: Double(step.distanceM), unit: UnitLength.meters)
                    .formatted(.measurement(width: .abbreviated, usage: .road))).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
        }
    }

    private func openInAppleMaps() {
        let mode = model.routes[safe: model.selectedRoute]?.file.mode
        let items: [MKMapItem]
        if let f = model.routes[safe: model.selectedRoute]?.file {
            items = [f.from, f.to].map { p in
                let item = MKMapItem(location: CLLocation(latitude: p.lat, longitude: p.lon), address: nil)
                item.name = p.title
                return item
            }
        } else {
            items = model.block.pins.map { p in
                let item = MKMapItem(location: CLLocation(latitude: p.lat, longitude: p.lon), address: nil)
                item.name = p.title
                return item
            }
        }
        let modeKey: String? = switch mode {
        case "walking": MKLaunchOptionsDirectionsModeWalking
        case "transit": MKLaunchOptionsDirectionsModeTransit
        case "driving": MKLaunchOptionsDirectionsModeDriving
        default: nil
        }
        MKMapItem.openMaps(with: items, launchOptions: modeKey.map { [MKLaunchOptionsDirectionsModeKey: $0] })
    }

    private func googleMapsURL() -> URL? {
        guard let f = model.routes[safe: model.selectedRoute]?.file else {
            guard let p = model.block.pins.first else { return nil }
            return URL(string: "comgooglemaps://?q=\(p.lat),\(p.lon)")
        }
        let mode = ["walking": "walking", "transit": "transit"][f.mode] ?? "driving"
        return URL(string: "comgooglemaps://?saddr=\(f.from.lat),\(f.from.lon)&daddr=\(f.to.lat),\(f.to.lon)&directionsmode=\(mode)")
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
