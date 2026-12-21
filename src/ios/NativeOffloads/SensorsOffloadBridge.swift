//
//  SensorsOffloadBridge.swift
//  SenkoApp
//
//  Core Motion side of `apple-sensors`: samples device motion, altimeter and activity and
//  normalizes the result into the ```sense block (contract: src/shared/blocks/sense/README.md).
//  Called synchronously from SensorsTool on a guest (non-main) thread.
//

#if !targetEnvironment(macCatalyst)
import CoreMotion
#endif
import Foundation

/// Everything one snapshot read, before normalization. Tests build it by hand.
struct SensorSample: Equatable {
    var time: Date
    /// Mean up vector (negated `CMDeviceMotion.gravity`), device coordinates, in g.
    var up: [Double]?
    /// RMS of user acceleration magnitude over the window, m/s².
    var userAccelRMS: Double?
    /// Magnetic heading of the top edge, degrees.
    var heading: Double?
    var pressureKPa: Double?
    var altitudeM: Double?
    /// Most recent Core Motion activity in the last 10 minutes, already mapped to the contract enum.
    var activity: String?
}

enum SensorSnapshotBuilder {
    /// Readings iOS never provides (Android-only sensors).
    static let neverAvailable = ["light_lux", "proximity"]

    /// The block for `sample`; values the parser would reject are dropped, so it always round-trips.
    static func block(_ sample: SensorSample) -> SenseBlock {
        let pressure = sample.pressureKPa.map { ($0 * 100).rounded() / 10 }.flatMap { SenseBlock.pressureRange.contains($0) ? $0 : nil }
        let altitude = sample.altitudeM.map { $0.rounded() }.flatMap { SenseBlock.altitudeRange.contains($0) ? $0 : nil }
        return SenseBlock(
            time: sample.time,
            activity: sample.activity.flatMap { SenseBlock.activities.contains($0) ? $0 : nil },
            motion: sample.userAccelRMS.flatMap { SenseBlock.motion(rms: $0) },
            orientation: sample.up.flatMap { $0.count == 3 ? SenseBlock.orientation(x: $0[0], y: $0[1], z: $0[2]) : nil },
            headingDeg: sample.heading.flatMap { SenseBlock.heading(NSNumber(value: $0)) },
            pressureHpa: pressure,
            altitudeM: altitude,
            lightLux: nil,
            proximity: nil)
    }

    /// The command's `data` object (same keys as `android-sensors snapshot`).
    static func output(_ sample: SensorSample, durationMs: Int, includeBlock: Bool, timeZone: TimeZone = .current) -> [String: Any] {
        let block = block(sample)
        var out = block.jsonObject(timeZone: timeZone)
        out.removeValue(forKey: "v")
        var unavailable: [String] = []
        for key in ["activity", "motion", "orientation", "heading_deg", "pressure_hpa", "altitude_m"] where out[key] == nil {
            unavailable.append(key)
        }
        out["unavailable"] = unavailable + neverAvailable
        if let rms = sample.userAccelRMS, rms.isFinite { out["accel_rms_ms2"] = HealthBlock.jsonNumber(rms, decimals: 2) }
        if out["heading_deg"] != nil { out["heading_reference"] = "magnetic" }
        if out["altitude_m"] != nil { out["altitude_source"] = "core_motion_absolute" }
        out["sample_ms"] = durationMs
        if includeBlock { out["sense_block"] = block.readings.isEmpty ? "" : block.fencedMarkdown(timeZone: timeZone) }
        return out
    }

    /// Contract activity for a Core Motion activity; nil when unknown or empty.
    static func activityName(stationary: Bool, walking: Bool, running: Bool, cycling: Bool, automotive: Bool) -> String? {
        // Several flags can be set (e.g. automotive + stationary at a red light): the most specific wins.
        if automotive { return "automotive" }
        if cycling { return "cycling" }
        if running { return "running" }
        if walking { return "walking" }
        if stationary { return "stationary" }
        return nil
    }
}

#if targetEnvironment(macCatalyst)
enum SensorsOffloadBridge {
    static func availability() -> [String: Any] {
        [
            "sensors": [
                "accelerometer": ["available": false],
                "gyroscope": ["available": false],
                "magnetometer": ["available": false],
                "device_motion": ["available": false],
                "barometer": ["available": false],
                "absolute_altitude": ["available": false],
                "activity": ["available": false],
                "pedometer": ["available": false],
            ],
            "motion_permission": "restricted",
            "activity_available": false,
        ]
    }

    static func snapshot(durationMs: Int, includeBlock: Bool) -> [String: Any] {
        let sample = SensorSample(time: Date(), up: nil, userAccelRMS: nil, heading: nil,
                                  pressureKPa: nil, altitudeM: nil, activity: nil)
        return SensorSnapshotBuilder.output(sample, durationMs: durationMs, includeBlock: includeBlock)
    }
}
#else
/// Lock-guarded accumulator shared with Core Motion's handler queue.
private final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var upSum = [0.0, 0.0, 0.0]
    private var accelSq = 0.0
    private var count = 0
    private var heading: Double?
    private var pressure: Double?
    private var altitude: Double?

    func addMotion(_ m: CMDeviceMotion, withHeading: Bool) {
        let g = 9.80665
        let a = m.userAcceleration
        lock.lock(); defer { lock.unlock() }
        upSum[0] -= m.gravity.x; upSum[1] -= m.gravity.y; upSum[2] -= m.gravity.z
        accelSq += (a.x * a.x + a.y * a.y + a.z * a.z) * g * g
        count += 1
        if withHeading, m.heading >= 0 { heading = m.heading }
    }

    func setPressure(_ kPa: Double) { lock.lock(); pressure = kPa; lock.unlock() }
    func setAltitude(_ m: Double) { lock.lock(); altitude = m; lock.unlock() }

    var hasAltimeterData: Bool { lock.lock(); defer { lock.unlock() }; return pressure != nil || altitude != nil }

    func sample(time: Date, activity: String?) -> SensorSample {
        lock.lock(); defer { lock.unlock() }
        let n = Double(count)
        return SensorSample(
            time: time,
            up: count > 0 ? upSum.map { $0 / n } : nil,
            userAccelRMS: count > 0 ? (accelSq / n).squareRoot() : nil,
            heading: heading,
            pressureKPa: pressure,
            altitudeM: altitude,
            activity: activity)
    }
}

enum SensorsOffloadBridge {
    // One motion manager per app (Apple's guidance); only used from the offload's guest thread.
    nonisolated(unsafe) private static let motion = CMMotionManager()
    nonisolated(unsafe) private static let altimeter = CMAltimeter()
    nonisolated(unsafe) private static let activityManager = CMMotionActivityManager()

    private static var motionAuthorized: Bool {
        let status = CMMotionActivityManager.authorizationStatus()
        return status != .denied && status != .restricted
    }

    /// `apple-sensors list`.
    static func availability() -> [String: Any] {
        let status: String
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized: status = "authorized"
        case .denied: status = "denied"
        case .restricted: status = "restricted"
        case .notDetermined: status = "not_determined"
        @unknown default: status = "unknown"
        }
        return [
            "sensors": [
                "accelerometer": ["available": motion.isAccelerometerAvailable],
                "gyroscope": ["available": motion.isGyroAvailable],
                "magnetometer": ["available": motion.isMagnetometerAvailable],
                "device_motion": ["available": motion.isDeviceMotionAvailable],
                "barometer": ["available": CMAltimeter.isRelativeAltitudeAvailable()],
                "absolute_altitude": ["available": CMAltimeter.isAbsoluteAltitudeAvailable()],
                "activity": ["available": CMMotionActivityManager.isActivityAvailable()],
                "pedometer": ["available": CMPedometer.isStepCountingAvailable()],
            ],
            "motion_permission": status,
            "activity_available": CMMotionActivityManager.isActivityAvailable(),
        ]
    }

    /// `apple-sensors snapshot`: samples for `durationMs` and returns the command's `data` object.
    static func snapshot(durationMs: Int, includeBlock: Bool) -> [String: Any] {
        let queue = OperationQueue()
        queue.name = "apple-sensors"
        queue.maxConcurrentOperationCount = 1
        let box = SampleBox()
        let activity = recentActivity(queue: queue)

        if motion.isDeviceMotionAvailable {
            let frames = CMMotionManager.availableAttitudeReferenceFrames()
            let withHeading = frames.contains(.xMagneticNorthZVertical)
            motion.deviceMotionUpdateInterval = 1.0 / 50
            motion.startDeviceMotionUpdates(using: withHeading ? .xMagneticNorthZVertical : .xArbitraryZVertical, to: queue) { m, _ in
                if let m { box.addMotion(m, withHeading: withHeading) }
            }
        }
        let altimeterAllowed = motionAuthorized
        if altimeterAllowed, CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: queue) { data, _ in
                if let data { box.setPressure(data.pressure.doubleValue) }
            }
        }
        if altimeterAllowed, CMAltimeter.isAbsoluteAltitudeAvailable() {
            altimeter.startAbsoluteAltitudeUpdates(to: queue) { data, _ in
                if let data { box.setAltitude(data.altitude) }
            }
        }

        Thread.sleep(forTimeInterval: Double(durationMs) / 1000)
        // The altimeter's first reading can take about a second; give it up to one more.
        if altimeterAllowed, CMAltimeter.isRelativeAltitudeAvailable() {
            let deadline = Date().addingTimeInterval(1)
            while !box.hasAltimeterData, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        }

        motion.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        if CMAltimeter.isAbsoluteAltitudeAvailable() { altimeter.stopAbsoluteAltitudeUpdates() }
        queue.waitUntilAllOperationsAreFinished()

        let sample = box.sample(time: Date(), activity: activity)
        return SensorSnapshotBuilder.output(sample, durationMs: durationMs, includeBlock: includeBlock)
    }

    /// Most recent activity in the last 10 minutes. The first call asks for Motion & Fitness access,
    /// so it waits for the user's answer; later calls give up after a few seconds.
    private static func recentActivity(queue: OperationQueue) -> String? {
        guard CMMotionActivityManager.isActivityAvailable(), motionAuthorized else { return nil }
        let waitSeconds: TimeInterval = CMMotionActivityManager.authorizationStatus() == .notDetermined ? 60 : 3
        let done = DispatchSemaphore(value: 0)
        let result = ActivityResult()
        let now = Date()
        activityManager.queryActivityStarting(from: now.addingTimeInterval(-600), to: now, to: queue) { activities, _ in
            if let last = activities?.last(where: { $0.confidence != .low && !$0.unknown }) ?? activities?.last {
                result.value = SensorSnapshotBuilder.activityName(
                    stationary: last.stationary, walking: last.walking, running: last.running,
                    cycling: last.cycling, automotive: last.automotive)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + waitSeconds)
        return result.value
    }
}

private final class ActivityResult: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    var value: String? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
#endif
