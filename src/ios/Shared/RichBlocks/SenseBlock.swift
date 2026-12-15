import Foundation

/// Readings of a ```sense block, in display order. Contract: src/shared/blocks/sense/README.md.
enum SenseReading: String, CaseIterable {
    case activity
    case motion
    case orientation
    case heading = "heading_deg"
    case altitude = "altitude_m"
    case pressure = "pressure_hpa"
    case light = "light_lux"
    case proximity
}

/// Parsed ```sense block (native, read-only). Contract: src/shared/blocks/sense/README.md.
struct SenseBlock: Equatable {
    static let maxBytes = 4096
    static let refreshPrompt = "Refresh my sensor readings."

    static let activities: Set<String> = ["stationary", "walking", "running", "cycling", "automotive"]
    static let motions: Set<String> = ["still", "moving", "vigorous"]
    static let orientations: Set<String> = ["face_up", "face_down", "portrait", "portrait_upside_down",
                                            "landscape_left", "landscape_right"]
    static let proximities: Set<String> = ["near", "far"]

    static let pressureRange = 300.0...1100.0
    static let altitudeRange = -500.0...9000.0
    static let lightRange = 0.0...200_000.0

    var time: Date
    var activity: String?
    var motion: String?
    var orientation: String?
    var headingDeg: Int?
    var pressureHpa: Double?
    var altitudeM: Double?
    var lightLux: Double?
    var proximity: String?

    /// Readings present, in display order.
    var readings: [SenseReading] { SenseReading.allCases.filter(has) }

    func has(_ reading: SenseReading) -> Bool {
        switch reading {
        case .activity: return activity != nil
        case .motion: return motion != nil
        case .orientation: return orientation != nil
        case .heading: return headingDeg != nil
        case .altitude: return altitudeM != nil
        case .pressure: return pressureHpa != nil
        case .light: return lightLux != nil
        case .proximity: return proximity != nil
        }
    }

    // MARK: Parsing

    /// nil when the body is not a renderable v1 block (the chat then shows a code block).
    static func parse(_ text: String, timeZone: TimeZone = .current) -> SenseBlock? {
        guard let root = BlockJSON.object(text, maxBytes: maxBytes), root["v"] != nil,
              let timeText = root["time"] as? String,
              let time = LenientTime.parse(timeText, timeZone: timeZone, allowDateOnly: false) else { return nil }
        let block = SenseBlock(
            time: time,
            activity: enumValue(root["activity"], activities),
            motion: enumValue(root["motion"], motions),
            orientation: enumValue(root["orientation"], orientations),
            headingDeg: heading(root["heading_deg"]),
            pressureHpa: number(root["pressure_hpa"], in: pressureRange),
            altitudeM: number(root["altitude_m"], in: altitudeRange),
            lightLux: number(root["light_lux"], in: lightRange),
            proximity: enumValue(root["proximity"], proximities))
        return block.readings.isEmpty ? nil : block
    }

    /// Exact, case-sensitive enum match; anything else is absent.
    private static func enumValue(_ raw: Any?, _ allowed: Set<String>) -> String? {
        (raw as? String).flatMap { allowed.contains($0) ? $0 : nil }
    }

    /// A finite JSON number in `range`; booleans and strings are not numbers.
    private static func number(_ raw: Any?, in range: ClosedRange<Double>) -> Double? {
        WeatherBlock.number(raw).flatMap { range.contains($0) ? $0 : nil }
    }

    /// [0, 360] as written, rounded half away from zero, 360 → 0.
    static func heading(_ raw: Any?) -> Int? {
        number(raw, in: 0...360).map { Int($0.rounded()) % 360 }
    }

    // MARK: Classification (contract "Classification")

    /// Orientation from the up vector (opposite to gravity, device coordinates).
    static func orientation(x: Double, y: Double, z: Double) -> String? {
        guard x.isFinite, y.isFinite, z.isFinite else { return nil }
        let n = (x * x + y * y + z * z).squareRoot()
        guard n > 0, n.isFinite else { return nil }
        let ux = x / n, uy = y / n, uz = z / n
        if abs(uz) >= 0.8 { return uz > 0 ? "face_up" : "face_down" }
        if abs(uy) >= abs(ux) { return uy > 0 ? "portrait" : "portrait_upside_down" }
        return ux > 0 ? "landscape_left" : "landscape_right"
    }

    /// Motion from the RMS of user acceleration in m/s².
    static func motion(rms: Double) -> String? {
        guard rms.isFinite, rms >= 0 else { return nil }
        if rms < 0.2 { return "still" }
        return rms < 4.0 ? "moving" : "vigorous"
    }

    private static let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    /// Eight-wind compass point for a heading in degrees.
    static func compassPoint(_ heading: Double) -> String {
        let i = Int(((heading + 22.5) / 45).rounded(.down)) % 8
        return points[(i + 8) % 8]
    }

    // MARK: Producing

    /// The block body producers emit: `time` in `timeZone`, numbers as given (producers round first).
    func jsonObject(timeZone: TimeZone = .current) -> [String: Any] {
        var o: [String: Any] = ["v": 1, "time": Self.formatTime(time, timeZone: timeZone)]
        if let activity { o["activity"] = activity }
        if let motion { o["motion"] = motion }
        if let orientation { o["orientation"] = orientation }
        if let headingDeg { o["heading_deg"] = headingDeg }
        if let pressureHpa { o["pressure_hpa"] = HealthBlock.jsonNumber(pressureHpa, decimals: 1) }
        if let altitudeM { o["altitude_m"] = HealthBlock.jsonNumber(altitudeM, decimals: 0) }
        if let lightLux { o["light_lux"] = HealthBlock.jsonNumber(lightLux, decimals: 0) }
        if let proximity { o["proximity"] = proximity }
        return o
    }

    func fencedMarkdown(timeZone: TimeZone = .current) -> String {
        "```sense\n\(BlockJSON.serialize(jsonObject(timeZone: timeZone)))\n```"
    }

    /// `yyyy-MM-dd'T'HH:mm:ss±HH:MM` (`Z` for UTC) in `timeZone`.
    static func formatTime(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        return f.string(from: date)
    }
}
