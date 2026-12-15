import Combine
import CoreLocation
import Foundation

/// Keeps one CLMonitor condition per enabled place. iOS holds the conditions and
/// relaunches Senko in the background when one changes, so `start()` runs at
/// every launch. Nothing touches CoreLocation until a place exists.
@MainActor
final class PlaceMonitor {
    static let shared = PlaceMonitor()

    private static let monitorName = "SenkoAutomationPlaces"
    private let store = AutomationStore.shared
    private var monitor: CLMonitor?
    private var events: Task<Void, Never>?
    private var subscription: AnyCancellable?
    private var syncing: Task<Void, Never>?

    func start() {
        guard subscription == nil else { return }
        // @Published sends before the store updates, so work from the value it hands over.
        subscription = store.$automations
            .map { Self.conditions(for: $0) }
            .removeDuplicates()
            .sink { [weak self] wanted in self?.sync(wanted) }
    }

    /// Asks once; after that iOS only changes it from Settings.
    func requestAccess() {
        CLLocationManager().requestAlwaysAuthorization()
    }

    nonisolated static func conditions(for automations: [SenkoAutomation]) -> [String: SenkoAutomation.Place] {
        var wanted: [String: SenkoAutomation.Place] = [:]
        for automation in automations {
            if let identifier = automation.monitorIdentifier { wanted[identifier] = automation.place }
        }
        return wanted
    }

    private func sync(_ wanted: [String: SenkoAutomation.Place]) {
        let previous = syncing
        syncing = Task {
            await previous?.value
            await apply(wanted)
        }
    }

    private func apply(_ wanted: [String: SenkoAutomation.Place]) async {
        guard !wanted.isEmpty || monitor != nil else { return }
        let monitor = await loadedMonitor()
        let existing = Set(await monitor.identifiers)
        for identifier in existing where wanted[identifier] == nil {
            await monitor.remove(identifier)
        }
        for (identifier, place) in wanted where !existing.contains(identifier) {
            let center = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
            let condition = CLMonitor.CircularGeographicCondition(center: center, radius: place.radius)
            // Assume the side that doesn't fire, so saving a place while standing in it runs nothing.
            await monitor.add(condition, identifier: identifier, assuming: place.event == .arrive ? .satisfied : .unsatisfied)
        }
    }

    private func loadedMonitor() async -> CLMonitor {
        if let monitor { return monitor }
        let created = await CLMonitor(Self.monitorName)
        monitor = created
        events = Task { [weak self] in
            do {
                for try await event in await created.events {
                    await self?.handle(identifier: event.identifier, state: event.state, date: event.date)
                }
            } catch {
                AppLogger(category: "PlaceMonitor").warning("Place events stopped: \(error.localizedDescription)")
            }
        }
        return created
    }

    private func handle(identifier: String, state: CLMonitor.Event.State, date: Date) {
        let inside: Bool
        switch state {
        case .satisfied: inside = true
        case .unsatisfied: inside = false
        default: return
        }
        guard let automation = store.automation(id: SenkoAutomation.id(fromMonitorIdentifier: identifier)),
              automation.firesOnPlaceChange(inside: inside, at: date),
              let place = automation.place else { return }
        let verb = inside ? "Arrived at" : "Left"
        AutomationRunner.start(automation, event: "\(verb) \(place.name) at \(date.formatted(date: .abbreviated, time: .shortened)).", source: "location")
    }
}
