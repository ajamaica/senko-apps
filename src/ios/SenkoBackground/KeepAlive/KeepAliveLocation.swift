import CoreLocation
import Foundation

/// CoreLocation is constructed only by setup, after scene creation has finished.
@MainActor
final class KeepAliveLocation: NSObject, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var activity: AnyObject?
    private var updates: Task<Void, Never>?
    private var armWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var periodic: Timer?
    private var armed = false
    private var active = false
    private var background = false
    private var enabled = false
    private var lastStreamUpdate = Date.distantPast
    var didAuthorize: (CLAuthorizationStatus) -> Void = { _ in }
    var didUpdate: () -> Void = {}

    var status: CLAuthorizationStatus { manager?.authorizationStatus ?? .notDetermined }
    private var permitted: Bool { status == .authorizedAlways || status == .authorizedWhenInUse }

    func setup() {
        guard manager == nil else { return }
        let location = CLLocationManager()
        manager = location
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        location.pausesLocationUpdatesAutomatically = false
        didAuthorize(location.authorizationStatus)
        retractOrphan()
    }

    func refreshAuthorization() {
        guard let manager else { return }
        didAuthorize(manager.authorizationStatus)
        reconcile()
    }

    func requestPermission() {
        setup()
        manager?.requestAlwaysAuthorization()
    }

    func enterBackground() {
        background = true
        guard !armed, armWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.armWork = nil
                guard self.background else { return }
                self.armed = true
                self.reconcile()
            }
        }
        armWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    func enterForeground() {
        background = false
        disarm()
        reconcile()
        retractOrphan()
    }

    func evaluate(active: Bool, periodicEnabled: Bool) {
        self.active = active
        enabled = periodicEnabled
        if !active { disarm() }
        reconcile()
        if !active { retractOrphan() }
    }

    func retractOrphan() {
        guard activity == nil, manager != nil, status != .notDetermined else { return }
        if #available(iOS 17, *) {
            CLBackgroundActivitySession().invalidate()
        }
    }

    func terminate() {
        active = false
        enterForeground()
    }

    private func disarm() {
        armWork?.cancel()
        armWork = nil
        armed = false
    }

    private func reconcile() {
        let shouldRun = active && background && armed && permitted
        if #available(iOS 17, *) {
            if shouldRun && activity == nil {
                retryWork?.cancel()
                retryWork = nil
                activity = CLBackgroundActivitySession()
                lastStreamUpdate = .distantPast
                updates = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    do {
                        for try await _ in CLLocationUpdate.liveUpdates() {
                            guard !Task.isCancelled, let self else { return }
                            let now = Date()
                            if now.timeIntervalSince(self.lastStreamUpdate) >= 5 {
                                self.lastStreamUpdate = now
                                self.didUpdate()
                            }
                        }
                    } catch {}
                    guard !Task.isCancelled else { return }
                    self?.streamEnded()
                }
            } else if !shouldRun {
                retryWork?.cancel()
                retryWork = nil
                updates?.cancel()
                updates = nil
                (activity as? CLBackgroundActivitySession)?.invalidate()
                activity = nil
            }
        }
        refreshPeriodic(shouldRun: shouldRun)
    }

    private func streamEnded() {
        updates = nil
        if #available(iOS 17, *) { (activity as? CLBackgroundActivitySession)?.invalidate() }
        activity = nil
        let shouldRun = active && background && armed && permitted
        refreshPeriodic(shouldRun: shouldRun)
        guard shouldRun else { return }
        // Retry both errors and normal stream completion without a tight failure loop.
        // Any intervening foreground, deactivation or permission change cancels this.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.retryWork = nil
                self?.reconcile()
            }
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func refreshPeriodic(shouldRun: Bool) {
        if shouldRun && enabled && updates == nil {
            guard periodic == nil, let manager else { return }
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = false
            manager.requestLocation()
            periodic = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.manager?.requestLocation() }
            }
        } else {
            periodic?.invalidate()
            periodic = nil
            manager?.stopUpdatingLocation()
            manager?.allowsBackgroundLocationUpdates = false
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.refreshAuthorization() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in self?.didUpdate() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
