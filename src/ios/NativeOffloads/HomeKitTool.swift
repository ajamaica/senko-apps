#if !targetEnvironment(macCatalyst)
import HomeKit
#endif
import Foundation

/// `apple-homekit`: list, search, read and control HomeKit accessories and scenes.
///
/// Progressive disclosure: `list` and `search` return compact rows, `get` the
/// full detail with fresh reads, `set`/`trigger` act.
enum HomeKitTool {
    static let name = "apple-homekit"

    static let help = """
        apple-homekit - Control HomeKit accessories

        USAGE:
          apple-homekit <command> [options]

        COMMANDS:
          list       List all homes, rooms, and accessories (compact)
          search     Search accessories by name, type, or room
          get        Get full accessory details with all characteristics
          set        Set characteristic value on an accessory
          scenes     List available scenes
          trigger    Execute a scene

        OPTIONS FOR EVERY COMMAND:
          --help, -h                    Print this help and exit with status 0; runs nothing else
          --compact                     Print the JSON on one line, not indented with sorted keys
          -q, --quiet                   Print only "data" ({} if none); on failure only "error"

        LIST OPTIONS:
          --block                       Also return home_block: a ```home card block.
                                        Paste it verbatim into your reply.
          --room <room>                 With --block: only this room (fuzzy)

        SEARCH OPTIONS:
          --query <name>                Search by accessory name (fuzzy)
          --type <category>             Filter by type: light, fan, thermostat,
                                        lock, door, sensor, switch, outlet, camera,
                                        speaker, blind, sprinkler, other
          --room <room>                 Filter by room name (fuzzy)

        GET OPTIONS:
          --name <accessory>            Accessory name (required)

        SET OPTIONS:
          --name <accessory>            Accessory name (required)
          --exact                       Only an exact (case-insensitive) name match;
                                        no substring fallback
          --characteristic <type>       Characteristic type (required)
          --value <val>                 Value to set (required). power: true|false,
                                        lock_target: locked|unlocked, door_target:
                                        open|closed, others: number (checked against
                                        the accessory's allowed range)

        TRIGGER OPTIONS:
          --name <scene>                Scene name (required)
          --exact                       Only an exact (case-insensitive) name match

        EXAMPLES:
          apple-homekit list
          apple-homekit list --block --room "Living Room"
          apple-homekit search --query "lamp"
          apple-homekit search --type light --room "bedroom"
          apple-homekit search --room "Kitchen"
          apple-homekit get --name "Living Room Light"
          apple-homekit set --name "Desk Lamp" --characteristic power --value 1
          apple-homekit set --name "Desk Lamp" --characteristic brightness --value 75
          apple-homekit scenes
          apple-homekit trigger --name "Good Night"

        """

    // Lock characteristic types were removed from the HomeKit SDK in iOS 26.
    // HAP Lock Mechanism UUIDs: current state = 0x1D, target state = 0x1E.
    private static let lockCurrentStateType = "0000001D-0000-1000-8000-0026BB765291"
    private static let lockTargetStateType = "0000001E-0000-1000-8000-0026BB765291"

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        #if targetEnvironment(macCatalyst)
        return call.fail(call.subcommand ?? "homekit", .notAvailable,
                         "HomeKit is not available on Mac.", exit: NativeTool.Exit.notAvailable)
        #else
        if let refused = call.refuseInBackgroundCheck() { return refused }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch command {
        case "list": return list(call)
        case "search": return search(call)
        case "get": return get(call)
        case "set": return set(call)
        case "scenes": return scenes(call)
        case "trigger": return trigger(call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: list, search, get, set, scenes, trigger. Use --help for details.")
        }
        #endif
    }

    #if !targetEnvironment(macCatalyst)

    // MARK: - Home manager

    /// HMHomeManager lives for the app's lifetime, created on main. Callers wait
    /// (up to 10 s) only until the first `homeManagerDidUpdateHomes`.
    private final class HomeManager: NSObject, HMHomeManagerDelegate, @unchecked Sendable {
        static let shared = HomeManager()

        let ready = DispatchSemaphore(value: 0)
        var isReady = false
        private(set) var manager: HMHomeManager!

        private override init() {
            super.init()
            let create = { [self] in
                manager = HMHomeManager()
                manager.delegate = self
            }
            if Thread.isMainThread { create() } else { DispatchQueue.main.sync(execute: create) }
        }

        func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
            if !isReady {
                isReady = true
                ready.signal()
            }
        }
    }

    private static func homeManager() -> HMHomeManager? {
        let shared = HomeManager.shared
        if shared.isReady { return shared.manager }
        _ = shared.ready.wait(timeout: .now() + 10)
        return shared.isReady ? shared.manager : nil
    }

    private static func unavailable(_ call: NativeToolCall, _ action: String,
                                    _ message: String = "HomeKit not available or timed out.") -> Int32 {
        call.fail(action, .notAvailable, message, exit: NativeTool.Exit.notAvailable)
    }

    /// `-[NSString containsString:]`, which is false for an empty needle (Swift's `contains` is true).
    private static func contains(_ haystack: String, _ needle: String) -> Bool {
        (haystack as NSString).contains(needle)
    }

    // MARK: - Names and categories

    private static let characteristicNames: [String: String] = [
        HMCharacteristicTypePowerState: "power",
        HMCharacteristicTypeBrightness: "brightness",
        HMCharacteristicTypeHue: "hue",
        HMCharacteristicTypeSaturation: "saturation",
        HMCharacteristicTypeCurrentTemperature: "current_temperature",
        HMCharacteristicTypeTargetTemperature: "target_temperature",
        HMCharacteristicTypeCurrentRelativeHumidity: "humidity",
        lockCurrentStateType: "lock_state",
        lockTargetStateType: "lock_target",
        HMCharacteristicTypeObstructionDetected: "obstruction",
        HMCharacteristicTypeCurrentDoorState: "door_state",
        HMCharacteristicTypeTargetDoorState: "door_target",
        HMCharacteristicTypeMotionDetected: "motion",
        HMCharacteristicTypeBatteryLevel: "battery_level",
    ]

    private static let characteristicTypes: [String: String] = [
        "power": HMCharacteristicTypePowerState,
        "brightness": HMCharacteristicTypeBrightness,
        "hue": HMCharacteristicTypeHue,
        "saturation": HMCharacteristicTypeSaturation,
        "target_temperature": HMCharacteristicTypeTargetTemperature,
        "lock_target": lockTargetStateType,
        "door_target": HMCharacteristicTypeTargetDoorState,
    ]

    private static func characteristicName(_ type: String) -> String { characteristicNames[type] ?? type }

    /// Ordered: the first service that maps to a category wins.
    private static let serviceCategories: [(String, String)] = [
        (HMServiceTypeLightbulb, "light"),
        (HMServiceTypeFan, "fan"),
        (HMServiceTypeThermostat, "thermostat"),
        (HMServiceTypeLockMechanism, "lock"),
        (HMServiceTypeGarageDoorOpener, "door"),
        (HMServiceTypeDoor, "door"),
        (HMServiceTypeWindow, "blind"),
        (HMServiceTypeWindowCovering, "blind"),
        (HMServiceTypeMotionSensor, "sensor"),
        (HMServiceTypeTemperatureSensor, "sensor"),
        (HMServiceTypeHumiditySensor, "sensor"),
        (HMServiceTypeContactSensor, "sensor"),
        (HMServiceTypeSmokeSensor, "sensor"),
        (HMServiceTypeCarbonMonoxideSensor, "sensor"),
        (HMServiceTypeCarbonDioxideSensor, "sensor"),
        (HMServiceTypeLightSensor, "sensor"),
        (HMServiceTypeOccupancySensor, "sensor"),
        (HMServiceTypeLeakSensor, "sensor"),
        (HMServiceTypeSwitch, "switch"),
        (HMServiceTypeOutlet, "outlet"),
        (HMServiceTypeSpeaker, "speaker"),
        (HMServiceTypeValve, "sprinkler"),
        (HMServiceTypeIrrigationSystem, "sprinkler"),
        (HMServiceTypeCameraControl, "camera"),
        (HMServiceTypeCameraRTPStreamManagement, "camera"),
    ]

    private static func category(_ accessory: HMAccessory) -> String {
        for service in accessory.services {
            if let match = serviceCategories.first(where: { $0.0 == service.serviceType }) { return match.1 }
        }
        return "other"
    }

    // MARK: - Dictionaries

    private static func compact(_ accessory: HMAccessory) -> [String: Any] {
        [
            "name": accessory.name,
            "room": accessory.room?.name ?? "Default Room",
            "category": category(accessory),
            "reachable": accessory.isReachable,
        ]
    }

    private static func jsonSafe(_ value: Any?) -> Any {
        guard let value else { return NSNull() }
        if value is NSString || value is NSNumber { return value }
        if let data = value as? Data { return data.base64EncodedString() }
        return (value as AnyObject).description ?? ""
    }

    private static func characteristic(_ c: HMCharacteristic) -> [String: Any] {
        var dict: [String: Any] = ["type": characteristicName(c.characteristicType), "value": jsonSafe(c.value)]
        var properties: [String] = []
        if c.properties.contains(HMCharacteristicPropertyReadable) { properties.append("readable") }
        if c.properties.contains(HMCharacteristicPropertyWritable) { properties.append("writable") }
        dict["properties"] = properties
        if let metadata = c.metadata {
            var meta: [String: Any] = [:]
            if let min = metadata.minimumValue { meta["min"] = min }
            if let max = metadata.maximumValue { meta["max"] = max }
            if let step = metadata.stepValue { meta["step"] = step }
            if let units = metadata.units { meta["units"] = units }
            if !meta.isEmpty { dict["metadata"] = meta }
        }
        return dict
    }

    /// Also the input of the ```home block (`HomeBlock.from`).
    private static func full(_ accessory: HMAccessory) -> [String: Any] {
        let services: [[String: Any]] = accessory.services
            .filter { $0.serviceType != HMServiceTypeAccessoryInformation }
            .map { ["name": $0.name, "type": $0.serviceType, "characteristics": $0.characteristics.map(characteristic)] }
        return [
            "name": accessory.name,
            "room": accessory.room?.name ?? "Default Room",
            "category": category(accessory),
            "reachable": accessory.isReachable,
            "blocked": accessory.isBlocked,
            "model": accessory.model ?? NSNull(),
            "manufacturer": accessory.manufacturer ?? NSNull(),
            "firmware_version": accessory.firmwareVersion ?? NSNull(),
            "services": services,
        ]
    }

    /// Case-insensitive; exact first, then substring unless `exact`.
    private static func findAccessory(_ manager: HMHomeManager, _ name: String, exact: Bool) -> HMAccessory? {
        let all = manager.homes.flatMap(\.accessories)
        let index = HomeKitBlockBridge.matchIndex(in: all.map(\.name), query: name, exact: exact)
        return index >= 0 ? all[index] : nil
    }

    /// Fresh reads of every readable characteristic, with one shared 10 s wait.
    private static func readCharacteristics(of accessories: [HMAccessory]) {
        let group = DispatchGroup()
        for accessory in accessories {
            for service in accessory.services {
                for c in service.characteristics where c.properties.contains(HMCharacteristicPropertyReadable) {
                    group.enter()
                    c.readValue { _ in group.leave() }
                }
            }
        }
        _ = group.wait(timeout: .now() + 10)
    }

    // MARK: - list

    private static let homeBlockMaxAccessories = 24

    /// ```home block for the primary home (else the first), optionally one room
    /// (fuzzy), with full detail for up to 24 accessories. Contract:
    /// src/shared/blocks/home/README.md. `set --name` / `trigger --name` take the
    /// first exact match in ANY home, so accessory names that repeat, and scenes
    /// that also exist in another home, are not offered as controls (ambiguous
    /// accessories become read-only in the block).
    private static func homeBlock(_ manager: HMHomeManager, room roomFilter: String?) -> String {
        guard let home = manager.homes.first(where: \.isPrimary) ?? manager.homes.first else { return "" }

        let accessoryNames = NSCountedSet()
        for h in manager.homes { for accessory in h.accessories { accessoryNames.add(accessory.name.lowercased()) } }

        let roomLower = roomFilter?.lowercased()
        let roomNames = NSMutableOrderedSet()
        var scope: [HMAccessory] = []
        for accessory in home.accessories {
            let roomName = accessory.room?.name ?? ""
            if let roomLower, !contains(roomName.lowercased(), roomLower) { continue }
            roomNames.add(roomName)
            scope.append(accessory)
            if scope.count == homeBlockMaxAccessories { break }
        }
        // Unreachable accessories would only time out.
        readCharacteristics(of: scope.filter(\.isReachable))

        let dicts: [NSDictionary] = scope.map {
            var dict = full($0)
            dict["ambiguous"] = accessoryNames.count(for: $0.name.lowercased()) > 1
            return dict as NSDictionary
        }

        let otherHomeScenes = Set(manager.homes.filter { $0 !== home }.flatMap(\.actionSets).map { $0.name.lowercased() })
        let scenes = home.actionSets.map(\.name).filter { !$0.isEmpty && !otherHomeScenes.contains($0.lowercased()) }

        var room: String?
        if roomLower != nil { room = roomNames.count == 1 ? roomNames.firstObject as? String : roomFilter }
        return HomeKitBlockBridge.homeBlock(home: home.name, room: room, accessories: dicts, scenes: scenes)
    }

    private static func list(_ call: NativeToolCall) -> Int32 {
        guard let manager = homeManager() else {
            return unavailable(call, "list", "HomeKit not available or timed out. Check Home setup.")
        }
        let homes: [[String: Any]] = manager.homes.map { home in
            let rooms: [[String: Any]] = home.rooms.map { room in
                let accessories = room.accessories.map(compact)
                return ["name": room.name, "accessories": accessories, "accessory_count": accessories.count]
            }
            return [
                "name": home.name,
                "is_primary": home.isPrimary,
                "rooms": rooms,
                "room_count": rooms.count,
                "accessory_count": home.accessories.count,
            ]
        }
        var data: [String: Any] = [
            "homes": homes,
            "home_count": homes.count,
            "hint": "Use 'apple-homekit search' to filter or 'apple-homekit get --name <name>' for full details.",
        ]
        if call.has("--block") { data["home_block"] = homeBlock(manager, room: call.value("--room")) }
        return call.ok("list", data)
    }

    // MARK: - search

    private static func search(_ call: NativeToolCall) -> Int32 {
        let query = call.value("--query"), type = call.value("--type"), room = call.value("--room")
        if query == nil, type == nil, room == nil {
            _ = call.help(help)
            return call.usage("search", "Specify at least one of --query, --type, or --room.")
        }
        guard let manager = homeManager() else { return unavailable(call, "search") }

        let queryLower = query?.lowercased(), typeLower = type?.lowercased(), roomLower = room?.lowercased()
        var results: [[String: Any]] = []
        for home in manager.homes {
            for accessory in home.accessories {
                if let queryLower, !contains(accessory.name.lowercased(), queryLower) { continue }
                if let typeLower, category(accessory).lowercased() != typeLower { continue }
                if let roomLower, !contains(accessory.room?.name.lowercased() ?? "", roomLower) { continue }
                results.append(compact(accessory))
            }
        }

        var data: [String: Any] = ["accessories": results, "count": results.count]
        if let query { data["query"] = query }
        if let type { data["type"] = type }
        if let room { data["room"] = room }
        if !results.isEmpty { data["hint"] = "Use 'apple-homekit get --name <name>' for full details." }
        return call.ok("search", data)
    }

    // MARK: - get

    private static func get(_ call: NativeToolCall) -> Int32 {
        let name = call.value("--name"), room = call.value("--room")
        if name == nil, room == nil {
            _ = call.help(help)
            return call.usage("get", "Specify --name <accessory> or --room <room>.")
        }
        guard let manager = homeManager() else { return unavailable(call, "get") }

        if let name {
            guard let accessory = findAccessory(manager, name, exact: false) else {
                return call.fail("get", .noData, "Accessory '\(name)' not found.")
            }
            readCharacteristics(of: [accessory])
            return call.ok("get", full(accessory))
        }

        // Full details for every accessory in the matching rooms.
        let roomFilter = room!
        let roomLower = roomFilter.lowercased()
        var accessories: [[String: Any]] = []
        for home in manager.homes {
            for room in home.rooms {
                let roomName = room.name.lowercased()
                guard roomName == roomLower || contains(roomName, roomLower) else { continue }
                for accessory in room.accessories {
                    readCharacteristics(of: [accessory])
                    accessories.append(full(accessory))
                }
            }
        }
        return call.ok("get", ["room": roomFilter, "accessories": accessories, "count": accessories.count])
    }

    // MARK: - set

    private static let integerFormats: Set<String> = [
        HMCharacteristicMetadataFormatInt, HMCharacteristicMetadataFormatUInt8,
        HMCharacteristicMetadataFormatUInt16, HMCharacteristicMetadataFormatUInt32,
        HMCharacteristicMetadataFormatUInt64,
    ]

    private static func set(_ call: NativeToolCall) -> Int32 {
        guard let name = call.value("--name"), let type = call.value("--characteristic"),
              let raw = call.value("--value")
        else {
            _ = call.help(help)
            return call.usage("set", "Required: --name <accessory> --characteristic <type> --value <val>")
        }
        let exact = call.has("--exact")
        guard let manager = homeManager() else { return unavailable(call, "set") }

        guard let accessory = findAccessory(manager, name, exact: exact) else {
            return call.fail("set", .noData, exact ? "No accessory named '\(name)'." : "Accessory '\(name)' not found.")
        }

        let resolvedType = characteristicTypes[type] ?? type
        let target = accessory.services.lazy.flatMap(\.characteristics).first {
            $0.characteristicType == resolvedType || characteristicName($0.characteristicType) == type
        }
        guard let target else {
            return call.fail("set", .noData, "Characteristic '\(type)' not found on '\(name)'.")
        }
        guard target.properties.contains(HMCharacteristicPropertyWritable) else {
            return call.usage("set", "Characteristic '\(type)' is read-only.")
        }

        // Value rules (booleans only for boolean characteristics, POSIX numbers,
        // lock/door words, range checks) live in HomeKitBlockBridge and are
        // tested in HomeKitBlockBridgeTests. Nothing is sent when they fail.
        let format = target.metadata?.format
        guard let value = HomeKitBlockBridge.coerceValue(raw, characteristic: characteristicName(target.characteristicType),
                                                         booleanFormat: format == HMCharacteristicMetadataFormatBool)
        else { return call.usage("set", "Invalid value '\(raw)' for '\(type)'.") }
        if let problem = HomeKitBlockBridge.rangeError(for: value, characteristic: type,
                                                       minimum: target.metadata?.minimumValue,
                                                       maximum: target.metadata?.maximumValue,
                                                       integerFormat: integerFormats.contains(format ?? "")) {
            return call.usage("set", problem)
        }

        let result = ErrorSlot()
        let done = DispatchSemaphore(value: 0)
        target.writeValue(value) { error in
            result.error = error
            done.signal()
        }
        guard done.wait(timeout: .now() + 10) == .success else {
            return call.fail("set", .internalError, "timed out after 10s")
        }
        if let error = result.error { return call.fail("set", .internalError, error.localizedDescription) }

        return call.ok("set", ["accessory": accessory.name, "characteristic": type, "value": value, "success": true])
    }

    // MARK: - scenes

    private static func scenes(_ call: NativeToolCall) -> Int32 {
        guard let manager = homeManager() else { return unavailable(call, "scenes") }
        var scenes: [[String: Any]] = []
        for home in manager.homes {
            for actionSet in home.actionSets {
                let actions: [[String: Any]] = actionSet.actions.compactMap { action in
                    guard let write = action as? HMCharacteristicWriteAction<NSCopying> else { return nil }
                    return [
                        "accessory": write.characteristic.service?.accessory?.name ?? "",
                        "characteristic": characteristicName(write.characteristic.characteristicType),
                        "target_value": write.targetValue,
                    ]
                }
                scenes.append([
                    "name": actionSet.name,
                    "home": home.name,
                    "action_count": actionSet.actions.count,
                    "type": actionSet.actionSetType,
                    "actions": actions,
                ])
            }
        }
        return call.ok("scenes", ["scenes": scenes, "count": scenes.count])
    }

    // MARK: - trigger

    private static func trigger(_ call: NativeToolCall) -> Int32 {
        guard let name = call.value("--name") else {
            _ = call.help(help)
            return call.usage("trigger", "--name <scene> is required.")
        }
        guard let manager = homeManager() else { return unavailable(call, "trigger") }

        let exact = call.has("--exact")
        let candidates = manager.homes.flatMap { home in home.actionSets.map { (home: home, scene: $0) } }
        let index = HomeKitBlockBridge.matchIndex(in: candidates.map(\.scene.name), query: name, exact: exact)
        guard index >= 0 else {
            return call.fail("trigger", .noData, exact ? "No scene named '\(name)'." : "Scene '\(name)' not found.")
        }
        let (home, scene) = candidates[index]

        let result = ErrorSlot()
        let done = DispatchSemaphore(value: 0)
        home.executeActionSet(scene) { error in
            result.error = error
            done.signal()
        }
        guard done.wait(timeout: .now() + 15) == .success else {
            return call.fail("trigger", .internalError, "timed out after 15s")
        }
        if let error = result.error { return call.fail("trigger", .internalError, error.localizedDescription) }

        return call.ok("trigger", ["scene": scene.name, "home": home.name, "triggered": true,
                                   "action_count": scene.actions.count])
    }
    #endif
}

/// Completion result handed from a HomeKit callback to the waiting handler thread.
private final class ErrorSlot: @unchecked Sendable {
    var error: Error?
}
