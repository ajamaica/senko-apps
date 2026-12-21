import Foundation
#if !targetEnvironment(macCatalyst)
import AlarmKit

// Existing scheduled attributes identify this exact empty metadata type.
struct SenkoAlarmMetadata: AlarmMetadata {}
#endif

enum AlarmOffloadBridge {
    #if targetEnvironment(macCatalyst)
    static func requestAuthorization(completion: @escaping (Bool, Error?) -> Void) {
        completion(false, failure(-3, "AlarmKit is not available on Mac."))
    }

    static func scheduleAlarm(withId id: String, fireDate: Date, label: String, repeatMode: String,
                              completion: @escaping (AlarmBridgeCreation?, Error?) -> Void) {
        completion(nil, failure(-3, "AlarmKit is not available on Mac."))
    }

    static func scheduleTimer(withId id: String, duration: TimeInterval, label: String,
                              completion: @escaping (AlarmBridgeCreation?, Error?) -> Void) {
        guard duration.isFinite, duration > 0, duration <= 31_536_000 else {
            completion(nil, failure(-2, "Invalid timer duration")); return
        }
        completion(nil, failure(-3, "AlarmKit is not available on Mac."))
    }

    static func listAlarms(completion: @escaping ([AlarmBridgeEntry]?, Error?) -> Void) {
        completion([], nil)
    }

    static func cancelAlarm(withId id: String, completion: @escaping (Bool, Error?) -> Void) {
        guard UUID(uuidString: id) != nil else { completion(false, failure(-1, "Invalid alarm ID")); return }
        completion(false, failure(-3, "AlarmKit is not available on Mac."))
    }

    static func cancelAllAlarms(completion: @escaping (Int, Error?) -> Void) {
        completion(0, nil)
    }
    #else
    static func requestAuthorization(completion: @escaping (Bool, Error?) -> Void) {
        Task {
            do {
                let manager = AlarmManager.shared
                switch manager.authorizationState {
                case .authorized: completion(true, nil)
                case .notDetermined: completion(try await manager.requestAuthorization() == .authorized, nil)
                default: completion(false, nil)
                }
            } catch { completion(false, error) }
        }
    }

    static func scheduleAlarm(withId id: String, fireDate: Date, label: String, repeatMode: String,
                              completion: @escaping (AlarmBridgeCreation?, Error?) -> Void) {
        Task {
            let choice = AlarmScheduleChoice(fireDate: fireDate, repeatMode: repeatMode)
            let schedule: Alarm.Schedule
            switch choice.schedule {
            case .relative(let hour, let minute, let days):
                schedule = .relative(.init(time: .init(hour: hour, minute: minute), repeats: .weekly(days ?? [])))
            default: schedule = .fixed(fireDate)
            }
            let presentation = AlarmPresentation(alert: .init(title: LocalizedStringResource(stringLiteral: label),
                stopButton: .init(text: "Stop", textColor: .white, systemImageName: "stop.circle")))
            let attributes = AlarmAttributes(presentation: presentation, metadata: SenkoAlarmMetadata(), tintColor: .blue)
            do {
                let alarm = try await AlarmManager.shared.schedule(id: UUID(uuidString: id) ?? UUID(),
                    configuration: .init(schedule: schedule, attributes: attributes))
                let storedID = alarm.id.uuidString
                AlarmLabelDatabase.shared.save(label, for: storedID)
                completion(.init(id: storedID, label: label, kind: .schedule(repeatMode: choice.repeatMode)), nil)
            } catch { completion(nil, error) }
        }
    }

    static func scheduleTimer(withId id: String, duration: TimeInterval, label: String,
                              completion: @escaping (AlarmBridgeCreation?, Error?) -> Void) {
        Task {
            guard duration.isFinite, duration > 0, duration <= 31_536_000 else {
                completion(nil, failure(-2, "Invalid timer duration")); return
            }
            let presentation = AlarmPresentation(alert: .init(title: LocalizedStringResource(stringLiteral: label),
                stopButton: .init(text: "Done", textColor: .green, systemImageName: "checkmark")))
            let attributes = AlarmAttributes(presentation: presentation, metadata: SenkoAlarmMetadata(), tintColor: .orange)
            do {
                let alarm = try await AlarmManager.shared.schedule(id: UUID(uuidString: id) ?? UUID(),
                    configuration: .init(countdownDuration: .init(preAlert: duration, postAlert: nil), attributes: attributes))
                let storedID = alarm.id.uuidString
                AlarmLabelDatabase.shared.save(label, for: storedID)
                completion(.init(id: storedID, label: label, kind: .timer(seconds: Int(duration))), nil)
            } catch { completion(nil, error) }
        }
    }

    static func listAlarms(completion: @escaping ([AlarmBridgeEntry]?, Error?) -> Void) {
        Task {
            let labels = AlarmLabelDatabase.shared.labels()
            let snapshotTime = Date()
            do {
                let alarms = try AlarmManager.shared.alarms
                AlarmLabelDatabase.shared.prune(keeping: Set(alarms.map { $0.id.uuidString }), snapshotTime: snapshotTime)
                completion(alarms.map { entry($0, label: labels[$0.id.uuidString]) }, nil)
            } catch { completion(nil, error) }
        }
    }

    static func cancelAlarm(withId id: String, completion: @escaping (Bool, Error?) -> Void) {
        guard let uuid = UUID(uuidString: id) else { completion(false, failure(-1, "Invalid alarm ID")); return }
        do {
            try AlarmManager.shared.cancel(id: uuid)
            AlarmLabelDatabase.shared.remove(uuid.uuidString)
            completion(true, nil)
        } catch { completion(false, error) }
    }

    static func cancelAllAlarms(completion: @escaping (Int, Error?) -> Void) {
        Task {
            var count = 0
            do {
                for alarm in try AlarmManager.shared.alarms {
                    try AlarmManager.shared.cancel(id: alarm.id)
                    AlarmLabelDatabase.shared.remove(alarm.id.uuidString)
                    count += 1
                }
                completion(count, nil)
            } catch { completion(count, error) }
        }
    }

    private static func entry(_ alarm: Alarm, label: String?) -> AlarmBridgeEntry {
        let state: AlarmBridgeEntry.State
        switch alarm.state {
        case .scheduled: state = .scheduled
        case .countdown: state = .countdown
        case .paused: state = .paused
        case .alerting: state = .alerting
        @unknown default: state = .unknown
        }
        let schedule: AlarmScheduleValue
        switch alarm.schedule {
        case nil: schedule = .none
        case .fixed(let date): schedule = .fixed(date)
        case .relative(let relative):
            let days: [Locale.Weekday]?
            switch relative.repeats {
            case .weekly(let weekly): days = weekly
            default: days = nil
            }
            schedule = .relative(hour: relative.time.hour, minute: relative.time.minute, weekdays: days)
        @unknown default: schedule = .unknown
        }
        return AlarmBridgeEntry(id: alarm.id, state: state, countdown: alarm.countdownDuration?.preAlert,
                                schedule: schedule, label: label, hasCountdown: alarm.countdownDuration != nil)
    }
    #endif

    private static func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "AlarmOffload", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
