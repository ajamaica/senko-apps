import CoreBluetooth

/// `apple-bluetooth`: BLE scan, connect, GATT discovery, read, write and notify.
/// The connection persists across commands in a shared `Central`.
enum BluetoothTool {
    static let name = "apple-bluetooth"

    static let help = """
        apple-bluetooth - Bluetooth Low Energy operations

        USAGE:
          apple-bluetooth <command> [options]

        COMMANDS:
          status         Get Bluetooth adapter status
          scan           Scan for nearby BLE peripherals
          connect        Connect to a peripheral by UUID
          disconnect     Disconnect from a peripheral
          services       List services and characteristics of a connected peripheral
          read           Read a characteristic value
          write          Write a value to a characteristic
          notify         Subscribe to a characteristic's notify/indicate updates

        OPTIONS:
          --help, -h              Print this help and exit with status 0; runs nothing else
          --compact               Print the JSON on one line, not indented with sorted keys
          -q, --quiet             Print only "data" ({} if none); on failure only "error"
          --duration <seconds>    Scan / notify duration (scan default: 5, notify default: 10, notify 0 = until Ctrl-C)
          --uuid <peripheral>     Peripheral UUID (for connect/disconnect/services/read/write/notify)
          --service <uuid>        Service UUID filter (for scan/read/write/notify)
          --characteristic <uuid> Characteristic UUID (for read/write/notify)
          --value <hex>           Hex-encoded value to write
          --value-string <text>   UTF-8 string value to write

        EXAMPLES:
          apple-bluetooth status
          apple-bluetooth scan --duration 10
          apple-bluetooth scan --service 180D
          apple-bluetooth connect --uuid <peripheral-uuid>
          apple-bluetooth services --uuid <peripheral-uuid>
          apple-bluetooth read --uuid <peripheral-uuid> --service 180D --characteristic 2A37
          apple-bluetooth write --uuid <peripheral-uuid> --service 180D --characteristic 2A39 --value 0100
          apple-bluetooth notify --uuid <peripheral-uuid> --service 180D --characteristic 2A37 --duration 15
          apple-bluetooth notify --uuid <peripheral-uuid> --service 180D --characteristic 2A37 --duration 0  # until Ctrl-C

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch command {
        case "status": return status(call)
        case "scan": return scan(call)
        case "connect": return connect(call)
        case "disconnect": return disconnect(call)
        case "services": return services(call)
        case "read": return read(call)
        case "write": return write(call)
        case "notify": return notify(call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Use --help for details.")
        }
    }

    // MARK: - Helpers

    private static let notConnected = "No peripheral connected. Run 'apple-bluetooth scan' then 'connect --uuid <uuid>' first."
    private static let notPoweredOn = "Bluetooth is not powered on. Check Settings > Bluetooth."

    private static func stateName(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: "powered_on"
        case .poweredOff: "powered_off"
        case .unauthorized: "unauthorized"
        case .unsupported: "unsupported"
        case .resetting: "resetting"
        default: "unknown"
        }
    }

    /// Pairs of UTF-16 units scanned as hex (`NSScanner` rules); pairs that don't
    /// scan are skipped, a trailing odd character is ignored.
    private static func data(fromHex hex: String) -> Data {
        let text = hex as NSString
        var data = Data()
        var i = 0
        while i + 1 < text.length {
            if let byte = Scanner(string: text.substring(with: NSRange(location: i, length: 2)))
                .scanUInt64(representation: .hexadecimal) {
                data.append(UInt8(truncatingIfNeeded: byte))
            }
            i += 2
        }
        return data
    }

    fileprivate static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// `-[NSString initWithData:encoding:]` with UTF-8.
    fileprivate static func utf8(_ data: Data) -> String? {
        NSString(data: data, encoding: String.Encoding.utf8.rawValue) as String?
    }

    /// True when `CBUUID(string:)` accepts `text`: a full UUID or 4 / 8 hex
    /// digits. Anything else makes it raise an Objective-C exception.
    static func isValidBluetoothUUID(_ text: String) -> Bool {
        if UUID(uuidString: text) != nil { return true }
        return (text.utf8.count == 4 || text.utf8.count == 8) && text.allSatisfy(\.isHexDigit) && text.allSatisfy(\.isASCII)
    }

    /// `invalid_args` (exit 2) for the first of `options` (name, value) whose
    /// value isn't a Bluetooth UUID; nil when they all are.
    private static func rejectInvalidUUIDs(_ call: NativeToolCall, _ action: String, _ options: [(String, String?)]) -> Int32? {
        for (option, value) in options {
            guard let value, !isValidBluetoothUUID(value) else { continue }
            return call.usage(action, "Invalid \(option) '\(value)': expected a UUID (e.g. 0000180D-0000-1000-8000-00805F9B34FB) or 4 or 8 hex digits (e.g. 180D).")
        }
        return nil
    }

    private static func characteristic(on peripheral: CBPeripheral, service: String, characteristic: String) -> CBCharacteristic? {
        let serviceID = CBUUID(string: service), characteristicID = CBUUID(string: characteristic)
        for s in peripheral.services ?? [] where s.uuid == serviceID {
            if let match = s.characteristics?.first(where: { $0.uuid == characteristicID }) { return match }
        }
        return nil
    }

    private static func knownPeripheral(_ ble: Central, _ uuid: UUID) -> CBPeripheral? {
        ble.central.retrievePeripherals(withIdentifiers: [uuid]).first
            ?? ble.discovered.first { $0.identifier == uuid }
    }

    /// Connects and waits up to 10 s; returns an error message or nil.
    private static func connect(_ ble: Central, _ peripheral: CBPeripheral) -> String? {
        ble.errorMessage = nil
        ble.connectedPeripheral = nil
        ble.drainStaleSignals()
        DispatchQueue.main.async { ble.central.connect(peripheral, options: nil) }
        _ = ble.semaphore.wait(timeout: .now() + 10)
        if let error = ble.errorMessage { return error }
        if ble.connectedPeripheral == nil { return "Connection timed out." }
        return nil
    }

    // MARK: - status / scan

    private static func status(_ call: NativeToolCall) -> Int32 {
        let ble = Central.shared
        ble.waitForPowerOn()

        // Drop a peripheral that disconnected behind our back.
        if let peripheral = ble.connectedPeripheral, peripheral.state != .connected {
            ble.connectedPeripheral = nil
            ble.cancelDisconnectTimer()
        }
        let connected = ble.connectedPeripheral
        var data: [String: Any] = [
            "state": stateName(ble.managerState),
            "is_scanning": ble.central.isScanning,
            "has_connected_peripheral": connected != nil,
        ]
        if let connected {
            data["connected_uuid"] = connected.identifier.uuidString
            data["connected_name"] = connected.name ?? NSNull()
        }
        switch ble.managerState {
        case .poweredOn:
            data["hint"] = connected != nil
                ? "Peripheral connected. Use 'apple-bluetooth services' to discover services, then 'read' or 'write' characteristics."
                : "Bluetooth is ready. Use 'apple-bluetooth scan' to discover nearby BLE peripherals."
        case .poweredOff:
            data["hint"] = "Bluetooth is off. Ask the user to enable it in Settings > Bluetooth."
        case .unauthorized:
            data["hint"] = "Bluetooth permission denied. Ask the user to enable it in Settings > Privacy > Bluetooth."
        default:
            break
        }
        return call.ok("status", data)
    }

    private static func scan(_ call: NativeToolCall) -> Int32 {
        if let exit = rejectInvalidUUIDs(call, "scan", [("--service", call.value("--service"))]) { return exit }
        let ble = Central.shared
        ble.waitForPowerOn()
        guard ble.managerState == .poweredOn else {
            return call.fail("scan", .notAvailable, notPoweredOn, exit: NativeTool.Exit.notAvailable)
        }

        var duration = call.value("--duration").map { ($0 as NSString).doubleValue } ?? 5.0
        if duration <= 0 || duration > 60 { duration = 5.0 }
        let services = call.value("--service").map { [CBUUID(string: $0)] }

        ble.discovered.removeAll()
        ble.discoveredInfo.removeAll()

        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            ble.central.scanForPeripherals(withServices: services, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                ble.central.stopScan()
                done.signal()
            }
        }
        _ = done.wait(timeout: .now() + duration + 2)

        let peripherals = ble.discoveredInfo
        return call.ok("scan", [
            "count": peripherals.count,
            "duration_seconds": duration,
            "peripherals": peripherals,
            "hint": peripherals.isEmpty
                ? "No devices found. Try 'apple-bluetooth scan --duration 15' for a longer scan, or ensure the target device is advertising."
                : "Use 'apple-bluetooth connect --uuid <peripheral-uuid>' to connect to a device, then 'services' to discover its capabilities.",
        ])
    }

    // MARK: - connect / disconnect

    private static func connect(_ call: NativeToolCall) -> Int32 {
        guard let uuidText = call.value("--uuid") else { return call.usage("connect", "--uuid is required.") }
        let ble = Central.shared
        ble.waitForPowerOn()
        guard let uuid = UUID(uuidString: uuidText) else { return call.usage("connect", "Invalid UUID format.") }
        guard let peripheral = knownPeripheral(ble, uuid) else {
            return call.fail("connect", .noData, "Peripheral not found. Run 'apple-bluetooth scan' first to discover nearby devices.")
        }
        if let error = connect(ble, peripheral) { return call.fail("connect", .internalError, error) }
        let data: [String: Any] = [
            "uuid": peripheral.identifier.uuidString,
            "name": peripheral.name ?? NSNull(),
            "state": "connected",
            "hint": "Connected (auto-disconnects after 5 min idle). Use 'apple-bluetooth services --uuid <uuid>' to discover available services and characteristics.",
        ]
        return call.ok("connect", data)
    }

    private static func disconnect(_ call: NativeToolCall) -> Int32 {
        let ble = Central.shared
        guard let peripheral = ble.connectedPeripheral else {
            return call.fail("disconnect", .noData, notConnected)
        }
        ble.drainStaleSignals()
        DispatchQueue.main.async { ble.central.cancelPeripheralConnection(peripheral) }
        _ = ble.semaphore.wait(timeout: .now() + 5)
        return call.ok("disconnect", ["uuid": peripheral.identifier.uuidString, "state": "disconnected"])
    }

    // MARK: - services

    /// Discovers services (10 s) and then each service's characteristics (5 s
    /// each). `onlyMissing` skips services whose characteristics are already
    /// known and stops at the first characteristic error.
    private static func discover(_ ble: Central, _ peripheral: CBPeripheral, onlyMissing: Bool) -> String? {
        ble.servicesDiscovered = false
        ble.errorMessage = nil
        peripheral.delegate = ble
        ble.drainStaleSignals()
        DispatchQueue.main.async { peripheral.discoverServices(nil) }
        _ = ble.semaphore.wait(timeout: .now() + 10)
        if let error = ble.errorMessage { return error }

        for service in peripheral.services ?? [] {
            if onlyMissing, !(service.characteristics ?? []).isEmpty { continue }
            ble.errorMessage = nil
            ble.drainStaleSignals()
            DispatchQueue.main.async { peripheral.discoverCharacteristics(nil, for: service) }
            _ = ble.semaphore.wait(timeout: .now() + 5)
            if onlyMissing, let error = ble.errorMessage { return error }
        }
        return nil
    }

    private static func services(_ call: NativeToolCall) -> Int32 {
        let ble = Central.shared
        guard let peripheral = ble.connectedPeripheral else {
            return call.fail("services", .noData, "No peripheral connected. Run 'apple-bluetooth scan' then 'apple-bluetooth connect --uuid <uuid>' first.")
        }
        if let error = discover(ble, peripheral, onlyMissing: false) {
            return call.fail("services", .internalError, error)
        }

        let services: [[String: Any]] = (peripheral.services ?? []).map { service in
            let characteristics: [[String: Any]] = (service.characteristics ?? []).map { c in
                var properties: [String] = []
                if c.properties.contains(.read) { properties.append("read") }
                if c.properties.contains(.write) { properties.append("write") }
                if c.properties.contains(.writeWithoutResponse) { properties.append("write_no_response") }
                if c.properties.contains(.notify) { properties.append("notify") }
                if c.properties.contains(.indicate) { properties.append("indicate") }
                return ["uuid": c.uuid.uuidString, "properties": properties]
            }
            return ["uuid": service.uuid.uuidString, "characteristics": characteristics]
        }
        ble.resetDisconnectTimer()
        let data: [String: Any] = [
            "uuid": peripheral.identifier.uuidString,
            "name": peripheral.name ?? NSNull(),
            "services": services,
            "hint": "Use 'apple-bluetooth read --uuid <uuid> --service <service-uuid> --characteristic <char-uuid>' to read a value, or 'write' to send data.",
        ]
        return call.ok("services", data)
    }

    // MARK: - read / write

    private static let characteristicNotFound = "Characteristic not found. Run 'apple-bluetooth services --uuid <uuid>' first to discover available characteristics."

    private static func read(_ call: NativeToolCall) -> Int32 {
        guard let service = call.value("--service"), let characteristicID = call.value("--characteristic") else {
            return call.usage("read", "--service and --characteristic are required.")
        }
        if let exit = rejectInvalidUUIDs(call, "read", [("--service", service), ("--characteristic", characteristicID)]) { return exit }
        let ble = Central.shared
        guard let peripheral = ble.connectedPeripheral else { return call.fail("read", .noData, notConnected) }
        guard let target = characteristic(on: peripheral, service: service, characteristic: characteristicID) else {
            return call.fail("read", .noData, characteristicNotFound)
        }

        ble.readValue = nil
        ble.errorMessage = nil
        peripheral.delegate = ble
        // Without the drain a stale token ends the wait at once and readValue
        // would be whatever the previous read left.
        ble.drainStaleSignals()
        DispatchQueue.main.async { peripheral.readValue(for: target) }
        guard ble.semaphore.wait(timeout: .now() + 10) == .success else {
            return call.fail("read", .internalError, "timed out after 10s")
        }
        if let error = ble.errorMessage { return call.fail("read", .internalError, error) }

        let value = ble.readValue ?? Data()
        ble.resetDisconnectTimer()
        let data: [String: Any] = [
            "service": service,
            "characteristic": characteristicID,
            "hex": hex(value),
            "bytes": value.count,
            "utf8": utf8(value) ?? NSNull(),
        ]
        return call.ok("read", data)
    }

    private static func write(_ call: NativeToolCall) -> Int32 {
        guard let service = call.value("--service"), let characteristicID = call.value("--characteristic") else {
            return call.usage("write", "--service and --characteristic are required.")
        }
        if let exit = rejectInvalidUUIDs(call, "write", [("--service", service), ("--characteristic", characteristicID)]) { return exit }
        var payload: Data?
        if let hexValue = call.value("--value") {
            payload = data(fromHex: hexValue)
        } else if let text = call.value("--value-string") {
            payload = Data(text.utf8)
        }
        guard let payload, !payload.isEmpty else {
            return call.usage("write", "--value <hex> or --value-string <text> is required.")
        }

        let ble = Central.shared
        guard let peripheral = ble.connectedPeripheral else { return call.fail("write", .noData, notConnected) }
        guard let target = characteristic(on: peripheral, service: service, characteristic: characteristicID) else {
            return call.fail("write", .noData, characteristicNotFound)
        }

        ble.writeSuccess = false
        ble.errorMessage = nil
        peripheral.delegate = ble
        let type: CBCharacteristicWriteType = target.properties.contains(.write) ? .withResponse : .withoutResponse
        ble.drainStaleSignals()
        DispatchQueue.main.async { peripheral.writeValue(payload, for: target, type: type) }
        if type == .withResponse {
            guard ble.semaphore.wait(timeout: .now() + 10) == .success else {
                return call.fail("write", .internalError, "timed out after 10s")
            }
        } else {
            // No response comes back; assume success after a short delay.
            usleep(100_000)
            ble.writeSuccess = true
        }
        if let error = ble.errorMessage { return call.fail("write", .internalError, error) }

        ble.resetDisconnectTimer()
        return call.ok("write", [
            "service": service,
            "characteristic": characteristicID,
            "bytes_written": payload.count,
            "write_type": type == .withResponse ? "with_response" : "without_response",
        ])
    }

    // MARK: - notify

    private static func notify(_ call: NativeToolCall) -> Int32 {
        guard let uuidText = call.value("--uuid"), let service = call.value("--service"),
              let characteristicID = call.value("--characteristic")
        else {
            return call.usage("notify", "--uuid, --service and --characteristic are required.")
        }
        guard let uuid = UUID(uuidString: uuidText) else {
            return call.usage("notify", "Invalid --uuid '\(uuidText)': expected a peripheral UUID from 'apple-bluetooth scan'.")
        }
        if let exit = rejectInvalidUUIDs(call, "notify", [("--service", service), ("--characteristic", characteristicID)]) { return exit }

        // Default 10 s; "0" means until SIGINT; negative or unparseable keeps the default.
        var duration: TimeInterval = 10
        var untilInterrupt = false
        if let text = call.value("--duration") {
            let parsed = (text as NSString).doubleValue
            if parsed == 0, text == "0" {
                untilInterrupt = true
                duration = 0
            } else if parsed > 0 {
                duration = parsed
            }
        }

        let ble = Central.shared
        ble.waitForPowerOn()
        guard ble.managerState == .poweredOn else {
            return call.fail("notify", .notAvailable, notPoweredOn, exit: NativeTool.Exit.notAvailable)
        }

        // Connect to the right peripheral (reconnecting if another one, or a
        // stale one, is current), then make sure GATT discovery has run.
        var peripheral: CBPeripheral
        if let existing = ble.connectedPeripheral, existing.identifier == uuid, existing.state == .connected {
            peripheral = existing
        } else {
            if let existing = ble.connectedPeripheral, existing.state != .connected {
                ble.connectedPeripheral = nil
                ble.cancelDisconnectTimer()
            }
            guard let found = knownPeripheral(ble, uuid) else {
                return call.fail("notify", .noData, "Peripheral not found. Run 'apple-bluetooth scan' first to discover nearby devices.")
            }
            if let error = connect(ble, found) { return call.fail("notify", .noData, error) }
            peripheral = ble.connectedPeripheral!
        }

        let services = peripheral.services ?? []
        let discovered = !services.isEmpty && services.allSatisfy { $0.characteristics != nil }
        if !discovered, let error = discover(ble, peripheral, onlyMissing: true) {
            return call.fail("notify", .internalError, error)
        }

        guard let target = characteristic(on: peripheral, service: service, characteristic: characteristicID) else {
            return call.fail("notify", .noData, "Characteristic not found. Run 'apple-bluetooth services --uuid <uuid>' to list available characteristics.")
        }
        guard target.properties.contains(.notify) || target.properties.contains(.indicate) else {
            return call.usage("notify", "Characteristic does not support notify or indicate. Inspect its 'properties' list via 'apple-bluetooth services'.")
        }

        // Arm the subscription so didUpdateValue routes samples into the buffer
        // instead of the read path.
        ble.takeSamples()
        ble.errorMessage = nil
        ble.notifyCharacteristic = target
        peripheral.delegate = ble
        while ble.notifyState.wait(timeout: .now()) == .success {}

        DispatchQueue.main.async { peripheral.setNotifyValue(true, for: target) }
        guard ble.notifyState.wait(timeout: .now() + 5) == .success else {
            ble.notifyCharacteristic = nil
            return call.fail("notify", .internalError, "Timed out waiting for subscription to activate.")
        }
        if let error = ble.errorMessage {
            ble.notifyCharacteristic = nil
            return call.fail("notify", .internalError, error)
        }

        // Ctrl-C ends the wait. The previous SIGINT action is restored after,
        // since the handler thread is reused for other tools.
        notifyInterrupted = 0
        var saved = sigaction()
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { _ in notifyInterrupted = 1 }
        sigemptyset(&action.sa_mask)
        sigaction(SIGINT, &action, &saved)

        let startedAt = Date()
        let deadline = untilInterrupt ? nil : startedAt.addingTimeInterval(duration)
        while notifyInterrupted == 0 {
            if let deadline, Date().timeIntervalSince(deadline) >= 0 { break }
            usleep(200_000)
        }
        sigaction(SIGINT, &saved, nil)

        DispatchQueue.main.async { peripheral.setNotifyValue(false, for: target) }
        // Best effort: the unsubscribe confirmation may never come.
        _ = ble.notifyState.wait(timeout: .now() + 2)
        ble.notifyCharacteristic = nil
        ble.resetDisconnectTimer()

        let samples = ble.takeSamples()
        return call.ok("notify", [
            "uuid": uuidText,
            "service": service,
            "characteristic": characteristicID,
            "duration_seconds": -startedAt.timeIntervalSinceNow,
            "count": samples.count,
            "samples": samples,
            "stopped_by": notifyInterrupted != 0 || untilInterrupt ? "sigint" : "duration",
            "hint": samples.isEmpty
                ? "No samples received during the subscription window. Confirm the peripheral is producing notifications on this characteristic."
                : "Subscription closed. Re-run with a longer --duration (or --duration 0 for Ctrl-C-only) to capture more samples.",
        ])
    }
}

/// Set by the SIGINT handler `notify` installs.
nonisolated(unsafe) private var notifyInterrupted: sig_atomic_t = 0

// MARK: - Central

/// Process-wide CoreBluetooth central that turns delegate callbacks into
/// semaphore signals for the blocking commands, and keeps the connection
/// between commands (auto-disconnect after 5 minutes idle).
private final class Central: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    static let shared = Central()

    private static let autoDisconnectTimeout: TimeInterval = 300

    var central: CBCentralManager!
    var discovered: [CBPeripheral] = []
    var discoveredInfo: [[String: Any]] = []
    var connectedPeripheral: CBPeripheral?
    var readValue: Data?
    var writeSuccess = false
    var errorMessage: String?
    var managerState: CBManagerState = .unknown
    var servicesDiscovered = false
    /// Signalled by every central/peripheral callback except notification-state changes.
    let semaphore = DispatchSemaphore(value: 0)
    /// Signalled by didUpdateNotificationState, so subscribing doesn't consume
    /// the read/write/discover tokens.
    let notifyState = DispatchSemaphore(value: 0)
    /// The characteristic `notify` is subscribed to (the peripheral owns it).
    weak var notifyCharacteristic: CBCharacteristic?
    private var samples: [[String: Any]] = []
    private let samplesLock = NSLock()
    private var disconnectTimer: DispatchSourceTimer?

    private override init() {
        super.init()
        // CoreBluetooth wants the manager created on main.
        let created = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            self.central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            created.signal()
        }
        _ = created.wait(timeout: .now() + 5)
    }

    /// Up to 3 s for the adapter to report powered on.
    func waitForPowerOn() {
        var i = 0
        while i < 30, managerState != .poweredOn {
            _ = semaphore.wait(timeout: .now() + 0.1)
            i += 1
        }
    }

    /// Drops tokens a late callback from an earlier, timed-out command left on
    /// the shared semaphore. Without this the next wait returns at once on the
    /// stale token and reads state its own callback never set (the previous
    /// read's value, a write success that never happened). Called before the
    /// request is issued, never between issuing and waiting, so a fast genuine
    /// callback isn't drained away.
    func drainStaleSignals() {
        var drained = 0
        while semaphore.wait(timeout: .now()) == .success { drained += 1 }
        if drained > 0 { NSLog("[BLE] dropped %lu stale semaphore token(s) from a previous command", drained) }
    }

    /// Restarts the idle timer; called after every command that uses the connection.
    func resetDisconnectTimer() {
        cancelDisconnectTimer()
        guard connectedPeripheral != nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.autoDisconnectTimeout, repeating: .never, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, let peripheral = connectedPeripheral else { return }
            NSLog("[BLE] Auto-disconnecting after %.0fs inactivity", Self.autoDisconnectTimeout)
            central.cancelPeripheralConnection(peripheral)
        }
        timer.resume()
        disconnectTimer = timer
    }

    func cancelDisconnectTimer() {
        disconnectTimer?.cancel()
        disconnectTimer = nil
    }

    /// Returns and clears the notify samples.
    @discardableResult
    func takeSamples() -> [[String: Any]] {
        samplesLock.lock(); defer { samplesLock.unlock() }
        let taken = samples
        samples.removeAll()
        return taken
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        managerState = central.state
        semaphore.signal()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if discovered.contains(where: { $0.identifier == peripheral.identifier }) { return }
        discovered.append(peripheral)

        var info: [String: Any] = [
            "uuid": peripheral.identifier.uuidString,
            "name": peripheral.name ?? NSNull(),
            "rssi": RSSI,
        ]
        if let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            info["advertised_services"] = services.map(\.uuidString)
        }
        if let connectable = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber { info["connectable"] = connectable }
        if let txPower = advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber { info["tx_power"] = txPower }
        discoveredInfo.append(info)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedPeripheral = peripheral
        resetDisconnectTimer()
        semaphore.signal()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        errorMessage = error?.localizedDescription ?? "Connection failed"
        semaphore.signal()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectedPeripheral = nil
        cancelDisconnectTimer()
        semaphore.signal()
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { errorMessage = error.localizedDescription }
        servicesDiscovered = true
        semaphore.signal()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error { errorMessage = error.localizedDescription }
        semaphore.signal()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        // Reads and notifications share this callback: updates for the
        // subscribed characteristic go to the sample buffer.
        if let target = notifyCharacteristic, characteristic === target, characteristic.isNotifying {
            if let error {
                // Keep streaming; just surface the error.
                errorMessage = error.localizedDescription
                return
            }
            let value = characteristic.value ?? Data()
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let sample: [String: Any] = [
                "timestamp": formatter.string(from: Date()),
                "value_hex": BluetoothTool.hex(value),
                "value_base64": value.base64EncodedString(),
                "value_string": BluetoothTool.utf8(value) ?? NSNull(),
            ]
            samplesLock.lock()
            samples.append(sample)
            samplesLock.unlock()
            return
        }
        if let error {
            errorMessage = error.localizedDescription
        } else {
            readValue = characteristic.value
        }
        semaphore.signal()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error { errorMessage = error.localizedDescription }
        notifyState.signal()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            errorMessage = error.localizedDescription
            writeSuccess = false
        } else {
            writeSuccess = true
        }
        semaphore.signal()
    }
}
