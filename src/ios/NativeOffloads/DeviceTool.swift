import UIKit

/// `apple-device`: device model, OS, memory, battery and storage.
enum DeviceTool {
    static let name = "apple-device"

    static let help = """
        apple-device - Query device information

        USAGE:
          apple-device [command] [options]

        COMMANDS:
          info       Full device info (model, OS, CPU, memory, disk, network)
                     (default when no command given)
          battery    Battery level and charging state
          storage    Disk space information

        OPTIONS FOR EVERY COMMAND:
          --help, -h   Print this help and exit with status 0; runs nothing else
          --compact    Print the JSON on one line, not indented with sorted keys
          -q, --quiet  Print only "data" ({} if none); on failure only "error"

        EXAMPLES:
          apple-device                   (same as: apple-device info)
          apple-device battery
          apple-device storage --compact

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        // Bare `apple-device` (or flags only) means the full dump.
        switch call.subcommand ?? "info" {
        case "info": return call.ok("info", info())
        case "battery": return call.ok("battery", battery())
        case "storage": return call.ok("storage", storage())
        case let other:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: info, battery, storage. Use --help for details.")
        }
    }

    private static func info() -> [String: Any] {
        let device: [String: Any]? = NativeTool.onMain {
            let device = UIDevice.current
            return [
                "name": device.name,
                "system_name": device.systemName,
                "system_version": device.systemVersion,
                "model": device.model,
                "localized_model": device.localizedModel,
                "identifier_for_vendor": device.identifierForVendor?.uuidString ?? "",
                "user_interface_idiom": device.userInterfaceIdiom == .mac ? "mac" : (device.userInterfaceIdiom == .pad ? "pad" : "phone"),
            ]
        }

        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(validatingCString: $0.bindMemory(to: CChar.self).baseAddress!) }

        let process = ProcessInfo.processInfo
        var task = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &task) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        var data: [String: Any] = [
            "machine": machine ?? "unknown",
            "processor_count": process.processorCount,
            "active_processor_count": process.activeProcessorCount,
            "physical_memory_bytes": process.physicalMemory,
            "physical_memory_gb": Double(process.physicalMemory) / (1024.0 * 1024.0 * 1024.0),
            "app_memory_bytes": status == KERN_SUCCESS ? task.resident_size as Any : NSNull(),
            "thermal_state": thermalState(process.thermalState),
            "is_low_power_mode": process.isLowPowerModeEnabled,
            "os_version": process.operatingSystemVersionString,
            "uptime_seconds": process.systemUptime,
            "storage": storage(),
        ]
        data["device"] = device
        data["battery"] = battery()
        return data
    }

    private static func battery() -> [String: Any]? {
        NativeTool.onMain {
            let device = UIDevice.current
            let wasEnabled = device.isBatteryMonitoringEnabled
            device.isBatteryMonitoringEnabled = true
            let level = device.batteryLevel
            let state = device.batteryState
            if !wasEnabled { device.isBatteryMonitoringEnabled = false }
            let stateName = switch state {
            case .unplugged: "unplugged"
            case .charging: "charging"
            case .full: "full"
            default: "unknown"
            }
            return [
                "level": level >= 0 ? level as Any : NSNull(),
                "level_percent": level >= 0 ? Int(Int32(level * 100)) as Any : NSNull(),
                "state": stateName,
                "monitoring_enabled": true,
            ]
        }
    }

    /// Free space the way Settings → General → iPhone Storage reports it.
    ///
    /// `NSFileSystemFreeSize` (statfs `f_bavail`) counts purgeable space (caches,
    /// evictable Photos copies) as unavailable; Settings counts it as available,
    /// and on a device with a large purgeable pool the two disagree badly (#102).
    /// `volumeAvailableCapacityForImportantUsage` includes space expected to be
    /// cleared by purging, which is the Settings number.
    /// - `total_bytes` stays on statfs: `volumeTotalCapacity` is Int-backed and
    ///   overflows on large volumes.
    /// - On any failure, fall back to the statfs figure rather than 0, which would
    ///   read as "device is full" and could make an agent delete user data.
    private static func storage() -> [String: Any] {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        } catch {
            return ["error": error.localizedDescription]
        }
        let total = (attributes[.systemSize] as? NSNumber)?.uint64Value ?? 0
        let freeExcludingPurgeable = (attributes[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0

        var free = freeExcludingPurgeable
        var includesPurgeable = false
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        // Read as a signed value: a negative sentinel must not wrap to ~1.8e19.
        if let important = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, important > 0 {
            free = UInt64(important)
            includesPurgeable = true
        }

        // Used and free come from the same figure so usage_percent stays consistent.
        let used = total > free ? total - free : 0
        let purgeable = includesPurgeable && free > freeExcludingPurgeable ? free - freeExcludingPurgeable : 0
        let gigabyte = 1024.0 * 1024.0 * 1024.0
        return [
            "total_bytes": total,
            "free_bytes": free,
            "used_bytes": used,
            "total_gb": Double(total) / gigabyte,
            "free_gb": Double(free) / gigabyte,
            "used_gb": Double(used) / gigabyte,
            "usage_percent": total > 0 ? Double(used) / Double(total) * 100.0 as Any : 0,
            "free_bytes_excluding_purgeable": freeExcludingPurgeable,
            "purgeable_bytes": purgeable,
            "free_includes_purgeable": includesPurgeable,
        ]
    }

    private static func thermalState(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}
