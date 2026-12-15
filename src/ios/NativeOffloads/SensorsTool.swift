import Foundation

/// `apple-sensors`: one snapshot of the phone's motion and environment sensors
/// as context for the agent. Sampling and normalization live in
/// SensorsOffloadBridge.swift; the readings follow the ```sense block contract
/// (src/shared/blocks/sense/README.md). Mirrors android-sensors.
enum SensorsTool {
    static let name = "apple-sensors"

    static let help = """
        apple-sensors - Snapshot of the phone's motion and environment sensors

        USAGE:
          apple-sensors [command] [options]

        COMMANDS:
          snapshot   Sample the sensors and print one reading (default)
          list       Which sensors this device has, and the Motion & Fitness permission

        SNAPSHOT OUTPUT:
          time          When the snapshot was taken
          activity      stationary | walking | running | cycling | automotive
                        (most recent in the last 10 minutes; needs Motion & Fitness access)
          motion        still | moving | vigorous (how much the phone moved while sampling)
          orientation   face_up | face_down | portrait | portrait_upside_down |
                        landscape_left | landscape_right
          heading_deg   Magnetic heading of the phone's top edge (0 = north)
          pressure_hpa  Barometric pressure
          altitude_m    Altitude (Core Motion absolute altitude)
          unavailable   Readings this device cannot provide (light and proximity are Android-only)

        OPTIONS:
          --duration <ms>  Sampling window, 200-5000 (default: 1000)
          --block          Add sense_block, a ```sense card to paste verbatim in your reply
          --help, -h       Show this help message
          --compact        Minimize JSON output
          -q, --quiet      Output only data field

        Step counts come from apple-healthkit; location from apple-location.

        EXAMPLES:
          apple-sensors
          apple-sensors snapshot --block
          apple-sensors list

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        switch call.subcommand ?? "snapshot" {
        case "list":
            return call.ok("list", SensorsOffloadBridge.availability())
        case "snapshot":
            // integerValue semantics: leading digits, 0 for garbage (then clamped to 200).
            let duration = min(max(call.value("--duration").map { ($0 as NSString).integerValue } ?? 1000, 200), 5000)
            return call.ok("snapshot", SensorsOffloadBridge.snapshot(durationMs: duration, includeBlock: call.has("--block")))
        case let other:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: snapshot, list. Use --help for details.")
        }
    }
}
