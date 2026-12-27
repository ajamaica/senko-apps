import GameController
import Observation

/// Whether a hardware keyboard is attached (plan ruling 13; design spec §3 "Detecting a hardware
/// keyboard"): `GCKeyboard.coalesced`, kept current from the connect and disconnect notifications,
/// as the chat does. The editors give it to `OfficeShellRules.showsKeyboardBar`.
@MainActor @Observable final class OfficeHardwareKeyboard {
    private(set) var attached = false
    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    #if DEBUG
    /// Tests: the value as given instead of the device's.
    static var testValue: Bool?
    #endif

    /// Starts following the keyboard. In DEBUG builds `-officeHardwareKeyboard YES|NO` fixes the value
    /// (the simulator reports whatever the Mac has).
    func start() {
        #if DEBUG
        if let value = Self.testValue {
            attached = value
            return
        }
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-officeHardwareKeyboard"), flag + 1 < arguments.count {
            attached = ["YES", "1", "true"].contains(arguments[flag + 1])
            return
        }
        #endif
        guard observers.isEmpty else { return }
        refresh()
        let center = NotificationCenter.default
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    private func refresh() {
        let now = GCKeyboard.coalesced != nil
        if attached != now { attached = now }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
