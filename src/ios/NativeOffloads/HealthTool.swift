#if !targetEnvironment(macCatalyst)
import HealthKit
#endif
import Foundation

/// `apple-healthkit`: query and log HealthKit data.
///
/// The commands live in `HealthTool+*.swift` by area; this file holds the
/// dispatcher and the store, authorization and query plumbing they share.
enum HealthTool {
    static let name = "apple-healthkit"
    static let defaultLimit: UInt = 100

    static let help = """
        apple-healthkit - Query and log iOS HealthKit data

        USAGE:
          apple-healthkit <command> [options]

        COMMANDS:
          steps         Query step count (daily buckets)
          basal-energy  Query basal (resting) energy burned (daily buckets, kcal)
          heart-rate    Query heart rate samples
          resting-heart-rate Query resting heart rate samples (bpm)
          vo2-max       Query VO2 max samples (mL/(kg·min)) — usually from Apple Watch
          sleep         Query sleep analysis
          workouts      Query workouts (with metadata: elevation, weather, etc.)
          cadence       Query walking speed and step length
          elevation     Query flights climbed / elevation (daily buckets)
          weight        Query body mass samples
          blood-oxygen  Query SpO2 samples
          blood-glucose Query blood glucose samples (mg/dL, mmol/L)
          hrv           Query heart rate variability (SDNN)
          nutrition     Query nutrition data (calories, protein, etc.)
          summary       Activity summary (rings)
          dashboard     Daily dashboard: steps, active energy, exercise, sleep, resting/
                        average heart rate, HRV, weight + today's rings. --days N (1-31,
                        default 7). --block adds health_block, a ```health fenced block:
                        paste it verbatim into your reply to show the health card.
          characteristic Read user profile (sex, DOB, blood type, skin type, wheelchair, move-mode)
          ecg           Read electrocardiogram samples (iOS 14+, Apple Watch)
          audiogram     Read hearing test samples (iOS 13+)
          vision-rx     Read vision prescriptions — glasses/contacts (iOS 16+)
          assessment    Read GAD-7 / PHQ-9 mental-health scored assessments (iOS 18+)
          state-of-mind Read mood / emotion log (iOS 18+)
          types         List ALL available HealthKit data types WITH descriptions —
                        use this to pick the right --type name for log / delete /
                        read commands. Output groups: quantity_types, category_types,
                        characteristic_types, special_types.
          batch         Read MULTIPLE metrics in one call — pass --types t1,t2,...
                        Subcommand names work as aliases (hrv → hrv-sdnn,
                        blood-oxygen → oxygen-saturation); results are keyed by the
                        name you asked for.
                        One authorization prompt covers every requested type;
                        returns each metric's data over the same date range in a
                        single envelope. Cumulative metrics (steps, distance,
                        energy, water, ...) are summed; others return latest N
                        samples. Prefer this over multiple subcommand calls.
          log           Write a sample to HealthKit
          log-blood-pressure  Write a blood-pressure reading (systolic + diastolic).
                        Required because the Health app only renders blood pressure as
                        a correlation; isolated systolic/diastolic writes via `log`
                        save successfully but never appear in the Blood Pressure card.
          delete        Delete samples written by this app (by UUID or date range)

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        DATE OPTIONS:
          --start <datetime>   Start time (ISO 8601 or relative: -7d, -2h)
          --end <datetime>     End time
          --days <N>           Last N days
          --today              Equivalent to --days 1
          --limit <N>          Maximum number of results (default: 100; batch applies
                               it PER TYPE and defaults to 20). Truncated results carry
                               a _warning and total_available.

        NUTRITION OPTIONS:
          --type <type>        calories, protein, carbs, fat, water, caffeine, sugar, fiber

        WORKOUTS OPTIONS:
          --type <name>        Filter by workout type name

        LOG OPTIONS:
          --type <type>        Type name (see below)
          --value <number|str> Value to log (required)
          --date <datetime>    Date for point-in-time samples (default: now)
          --start <datetime>   Start time (for duration-based category types)
          --end <datetime>     End time (for duration-based category types)
          --cycle-start        menstrual-flow only: this day starts a period
          NOTE: blood-pressure-systolic / blood-pressure-diastolic are rejected
                here; use `log-blood-pressure` instead so the entry shows up in
                the Health app.

        LOG-BLOOD-PRESSURE OPTIONS:
          --systolic <mmHg>    Systolic value (top number, required)
          --diastolic <mmHg>   Diastolic value (bottom number, required)
          --date <datetime>    Measurement time (default: now)
          Example: apple-healthkit log-blood-pressure --systolic 120 --diastolic 80

        DELETE OPTIONS:
          --type <type>        Type name (required; same names as log)
          --id <uuid>          Delete a single sample by UUID
          --today              Delete all matching samples from today
          --days <N>           Delete matching samples from the last N days
          --start/--end        Explicit date range
          Note: only samples written by this app can be deleted.

        DISCOVERING TYPES (recommended for LLMs):
          Run `apple-healthkit types` to list every supported quantity / category /
          characteristic type with a one-line description and unit. Use the `desc`
          field to pick the type that best matches the user's question, then pass
          `name` as --type to log / delete / read commands.

        QUANTITY TYPE GROUPS (subset — run `types` for full list with descriptions):
          Body:        weight, height, bmi, body-fat, lean-body-mass, waist-circumference
          Vitals:      heart-rate, blood-pressure-{systolic,diastolic}, body-temperature,
                       oxygen-saturation, respiratory-rate, blood-glucose, blood-alcohol,
                       electrodermal-activity, peripheral-perfusion-index,
                       atrial-fibrillation-burden
          Cardio fit:  resting-heart-rate, walking-heart-rate-average,
                       heart-rate-recovery, vo2-max, hrv-sdnn
          Activity:    steps, distance-* (walking-running, cycling, swimming, wheelchair,
                       downhill-snow, cross-country-skiing, paddle-sports, rowing, skating-sports),
                       active-energy, basal-energy, flights-climbed, push-count,
                       swimming-strokes, apple-{exercise,move,stand}-time, physical-effort
          Mobility:    walking-{speed,step-length,asymmetry,double-support,steadiness},
                       stair-{ascent,descent}-speed, six-minute-walk-test,
                       running-{speed,power,stride-length,vertical-oscillation,ground-contact-time}
          Sleep:       sleeping-wrist-temperature, sleeping-breathing-disturbances
          Hearing:     environmental-audio-exposure, environmental-sound-reduction,
                       headphone-audio-exposure
          Environment: time-in-daylight, underwater-depth, water-temperature, uv-exposure
          Workout:     workout-effort, estimated-workout-effort
          Cycling:     cycling-{power,cadence,speed,ftp} (iOS 17+)
          Nutrition:   calories, protein, carbs, fat[+saturated/mono/poly], cholesterol,
                       sugar, fiber, sodium, water, caffeine, calcium, iron, potassium,
                       magnesium, zinc, selenium, copper, manganese, chromium, molybdenum,
                       phosphorus, iodine, chloride, biotin, folate, niacin,
                       pantothenic-acid, riboflavin, thiamin, vitamin-{a,b6,b12,c,d,e,k}
          Other:       insulin-delivery, alcoholic-beverages, number-of-times-fallen

        CATEGORY TYPE GROUPS (subset — run `types` for full list with descriptions):
          Symptoms (severity 0-3 / not-present|mild|moderate|severe):
            acne, headache, constipation, heartburn, hot-flashes, bladder-incontinence,
            loss-of-{taste,smell}, nausea, vomiting, diarrhea, abdominal-cramps, bloating,
            fatigue, fever, chills, dizziness, chest-tightness, coughing, sore-throat,
            runny-nose, sinus-congestion, shortness-of-breath, wheezing, hair-loss,
            dry-skin, night-sweats, pelvic-pain, lower-back-pain, breast-pain,
            memory-lapse, rapid-pounding-heartbeat, skipped-heartbeat,
            vaginal-dryness, fainting, generalized-body-ache
            mood-changes, sleep-changes (not-present|present)
            appetite-changes (unspecified|no-change|decreased|increased)
          Reproductive (enum --value, see `types` for valid values):
            menstrual-flow, intermenstrual-bleeding, persistent-intermenstrual-bleeding,
            prolonged-menstrual-periods, infrequent-menstrual-cycles, irregular-menstrual-cycles,
            ovulation-test, progesterone-test, cervical-mucus, sexual-activity,
            pregnancy, pregnancy-test, bleeding-during-pregnancy, bleeding-after-pregnancy,
            contraceptive, lactation
          Duration-based (use --start/--end instead of --date):
            sleep (inBed|asleep|awake|rem|core|deep), mindful-session, toothbrushing,
            handwashing, sleep-apnea-event
          Cardio events:
            high-heart-rate-event, low-heart-rate-event, irregular-heart-rhythm-event,
            low-cardio-fitness-event, hypertension-event
          Audio events:
            audio-exposure-event, environmental-audio-exposure-event,
            headphone-audio-exposure-event
          Other:
            apple-stand-hour (idle|stood), walking-steadiness-event

        CHARACTERISTIC TYPES (read-only, via `characteristic` subcommand):
          biological-sex, date-of-birth, blood-type, fitzpatrick-skin-type,
          wheelchair-use, activity-move-mode

        EXAMPLES:
          apple-healthkit steps --today
          apple-healthkit heart-rate --days 1 --limit 10
          apple-healthkit resting-heart-rate --days 30
          apple-healthkit vo2-max --days 90
          apple-healthkit sleep --days 7 --compact -q
          apple-healthkit workouts --days 30 --type Running
          apple-healthkit weight --days 90
          apple-healthkit blood-oxygen --days 7
          apple-healthkit blood-glucose --days 7
          apple-healthkit hrv --days 7
          apple-healthkit nutrition --days 7 --type protein
          apple-healthkit summary --days 7
          apple-healthkit dashboard --block --days 7
          apple-healthkit batch --types steps,active-energy,heart-rate,sleep --days 1
          apple-healthkit types
          apple-healthkit log --type weight --value 75.5
          apple-healthkit log --type water --value 500
          apple-healthkit log --type heart-rate --value 72
          apple-healthkit log --type headache --value moderate
          apple-healthkit log --type sleep --value deep --start 2024-01-01T23:00 --end 2024-01-02T07:00
          apple-healthkit delete --type folate --today
          apple-healthkit delete --type water --days 1
          apple-healthkit delete --type headache --id 12345678-1234-1234-1234-123456789abc

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        #if targetEnvironment(macCatalyst)
        return call.fail(call.subcommand ?? "healthkit", .notAvailable,
                         "HealthKit is not available on Mac.", exit: NativeTool.Exit.notAvailable)
        #else
        if let refused = call.refuseInBackgroundCheck() { return refused }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch command {
        case "steps": return steps(call)
        case "basal-energy": return basalEnergy(call)
        case "heart-rate": return heartRate(call)
        case "sleep": return sleep(call)
        case "workouts": return workouts(call)
        case "cadence": return cadence(call)
        case "elevation": return elevation(call)
        case "weight": return weight(call)
        case "blood-oxygen": return bloodOxygen(call)
        case "blood-glucose": return bloodGlucose(call)
        case "hrv": return hrv(call)
        case "resting-heart-rate": return restingHeartRate(call)
        case "vo2-max": return vo2Max(call)
        case "nutrition": return nutrition(call)
        case "summary": return summary(call)
        case "types": return types(call)
        case "log": return log(call)
        case "log-blood-pressure": return logBloodPressure(call)
        case "delete": return delete(call)
        case "characteristic": return characteristic(call)
        case "ecg": return ecg(call)
        case "audiogram": return audiogram(call)
        case "vision-rx": return visionPrescriptions(call)
        case "assessment": return assessment(call)
        case "state-of-mind": return stateOfMind(call)
        case "batch": return batch(call)
        case "dashboard": return dashboard(call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: steps, basal-energy, heart-rate, resting-heart-rate, vo2-max, sleep, workouts, cadence, elevation, weight, blood-oxygen, blood-glucose, hrv, nutrition, summary, types, log, log-blood-pressure, delete, batch, characteristic, ecg, audiogram, vision-rx, assessment, state-of-mind, dashboard. Use --help for details.")
        }
        #endif
    }

    #if !targetEnvironment(macCatalyst)
    static let logger = AppLogger(category: "HealthKit")

    // MARK: - Store

    private static let storeLock = NSLock()
    nonisolated(unsafe) private static var cachedStore: HKHealthStore?

    static var store: HKHealthStore {
        storeLock.lock(); defer { storeLock.unlock() }
        if let cachedStore { return cachedStore }
        let created = HKHealthStore()
        cachedStore = created
        return created
    }

    /// Drops the cached store. iOS sometimes keeps a stale "denied" state on an
    /// instance after the user enables the permission in Settings; a fresh
    /// store reads the current state.
    static func resetStore() {
        storeLock.lock(); cachedStore = nil; storeLock.unlock()
    }

    // MARK: - Authorization

    /// Every invocation runs on its own guest thread, but iOS presents one
    /// HealthKit permission sheet at a time and overlapping requests silently
    /// fail. Requests therefore queue here, one at a time.
    private static let authQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "com.usesenko.healthkit.auth"
        return queue
    }()

    /// Requests HealthKit access, blocking until the user answers. Returns nil
    /// when granted, otherwise the message to report.
    static func authorize(read: Set<HKObjectType>, share: Set<HKSampleType>? = nil) -> String? {
        guard HKHealthStore.isHealthDataAvailable() else { return "HealthKit is not available on this device" }
        let thread: UInt64 = { var id: UInt64 = 0; pthread_threadid_np(nil, &id); return id }()
        logger.info("[auth] [tid=\(thread)] enqueuing auth request (read=\(read.count) share=\(share?.count ?? 0) types)")
        let outcome = HealthSlot<(granted: Bool, error: Error?)>((false, nil))
        let operation = BlockOperation {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                // HealthKit raises an Objective-C exception (which would abort the
                // app) when a type may not be requested on this OS version.
                let exception = catchObjCException {
                    store.requestAuthorization(toShare: share, read: read) { success, error in
                        logger.info("[auth] [tid=\(thread)] authorization completed: success=\(success) error=\(error?.localizedDescription ?? "(none)")")
                        outcome.value = (success, error)
                        done.signal()
                    }
                }
                if let exception {
                    logger.error("[auth] [tid=\(thread)] exception from requestAuthorization: \(exception.name) — \(exception.reason ?? "(no reason)")")
                    outcome.value = (false, NSError(domain: HKErrorDomain, code: HKError.Code.errorAuthorizationDenied.rawValue, userInfo: [
                        NSLocalizedDescriptionKey: "HealthKit rejected the authorization request: \(exception.reason ?? exception.name)",
                    ]))
                    done.signal()
                }
            }
            if done.wait(timeout: .now() + 120) == .timedOut {
                logger.error("[auth] [tid=\(thread)] authorization timed out after 120s")
            }
            // Give iOS time to dismiss the permission sheet; presenting the next
            // one too early fails without ever calling the completion.
            let cooldown = DispatchSemaphore(value: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { cooldown.signal() }
            _ = cooldown.wait(timeout: .now() + 2)
        }
        authQueue.addOperations([operation], waitUntilFinished: true)
        let result = outcome.value
        logger.info("[auth] [tid=\(thread)] auth queue returned (granted=\(result.granted))")
        if result.granted { return nil }
        let reason = result.error?.localizedDescription ?? "HealthKit access not granted"
        return "\(reason). To grant access, open Settings > Health > Data Access & Devices > Senko and enable the required categories."
    }

    /// Requests access and, when refused, prints `authorization_denied` and
    /// returns exit 3. Nil when granted.
    static func requireAccess(_ call: NativeToolCall, _ action: String,
                              read: Set<HKObjectType>, share: Set<HKSampleType>? = nil) -> Int32? {
        guard let message = authorize(read: read, share: share) else { return nil }
        return call.fail(action, .authorizationDenied, message, exit: NativeTool.Exit.authDenied)
    }

    /// True for the HealthKit errors a write gets when the user denied it.
    static func isAuthError(_ error: Error?) -> Bool {
        guard let error = error as NSError?, error.domain == HKErrorDomain else { return false }
        return error.code == HKError.Code.errorAuthorizationDenied.rawValue
            || error.code == HKError.Code.errorAuthorizationNotDetermined.rawValue
    }

    // MARK: - Read errors (GH#128)

    // A failed or timed-out read must never print `ok:true` with no rows: a
    // locked device (Shortcuts running an agent in the background) makes every
    // read fail, and "no data" there made the agent tell users they had none.

    static let errorDomain = "SenkoHealthKitOffload"
    static let queryTimeoutCode = 1

    static func timeoutError(_ what: String) -> NSError {
        NSError(domain: errorDomain, code: queryTimeoutCode, userInfo: [
            NSLocalizedDescriptionKey: "HealthKit \(what) query did not return within 15s. The store may be locked (reads are blocked while the device is locked, including Shortcuts-triggered background runs) or busy.",
        ])
    }

    static func readErrorCode(_ error: Error) -> String {
        let error = error as NSError
        if error.domain == errorDomain, error.code == queryTimeoutCode { return "query_timeout" }
        if isAuthError(error) { return NativeTool.ErrorCode.authorizationDenied.rawValue }
        return NativeTool.ErrorCode.internalError.rawValue
    }

    static func readErrorMessage(_ error: Error, _ what: String) -> String {
        let error = error as NSError
        return "HealthKit \(what) query failed: \(error.localizedDescription) (domain=\(error.domain) code=\(error.code))"
    }

    /// Prints the error envelope for a read that failed or timed out.
    static func failRead(_ call: NativeToolCall, _ action: String, _ what: String, _ error: Error) -> Int32 {
        let nsError = error as NSError
        logger.error("[read] \(action) failed: domain=\(nsError.domain) code=\(nsError.code) desc=\(nsError.localizedDescription)")
        let message = readErrorMessage(error, what)
        call.emit(["ok": false, "tool": name, "action": action,
                   "error": ["code": readErrorCode(error), "message": message],
                   "timestamp": NativeTool.format(Date())])
        return isAuthError(error) ? NativeTool.Exit.authDenied : NativeTool.Exit.error
    }

    // MARK: - Queries

    // Every query waits 15s; on timeout the handler may still fire later, so
    // its result is ignored and the timeout reported instead.

    static let newestFirst = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]

    /// Samples of `type`; `limit` 0 means no limit. An empty array is a real
    /// "no samples"; failures throw.
    static func querySamples(_ type: HKSampleType, _ predicate: NSPredicate?, limit: UInt,
                             sort: [NSSortDescriptor]?) throws -> [HKSample] {
        let result = HealthSlot<(samples: [HKSample]?, error: Error?)>((nil, nil))
        let done = DispatchSemaphore(value: 0)
        let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: Int(bitPattern: limit),
                                  sortDescriptors: sort) { _, samples, error in
            result.value = (samples, error)
            done.signal()
        }
        store.execute(query)
        guard done.wait(timeout: .now() + 15) == .success else { throw timeoutError(type.identifier) }
        let (samples, error) = result.value
        if let error { throw error }
        return samples ?? []
    }

    /// Number of samples matching `predicate`; 0 when the count itself fails,
    /// which only suppresses a truncation warning.
    static func countSamples(_ type: HKSampleType, _ predicate: NSPredicate?) -> UInt {
        (try? UInt(querySamples(type, predicate, limit: UInt(HKObjectQueryNoLimit), sort: nil).count)) ?? 0
    }

    /// Statistics buckets of `interval` from `start` to `end`. An empty array is
    /// a genuinely empty range; failures throw.
    static func statistics(_ type: HKQuantityType, _ predicate: NSPredicate?, options: HKStatisticsOptions,
                           anchor: Date, interval: DateComponents, from start: Date, to end: Date) throws -> [HKStatistics] {
        let result = HealthSlot<(stats: [HKStatistics]?, error: Error?)>((nil, nil))
        let done = DispatchSemaphore(value: 0)
        let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate, options: options,
                                                anchorDate: anchor, intervalComponents: interval)
        query.initialResultsHandler = { _, collection, error in
            if let error {
                result.value = (nil, error)
            } else if let collection {
                var stats: [HKStatistics] = []
                collection.enumerateStatistics(from: start, to: end) { statistic, _ in stats.append(statistic) }
                result.value = (stats, nil)
            } else {
                // A nil collection without an error is what used to produce silent zeros.
                result.value = (nil, NSError(domain: errorDomain, code: queryTimeoutCode, userInfo: [
                    NSLocalizedDescriptionKey: "HealthKit returned no statistics collection and no error. The store may be locked or unavailable.",
                ]))
            }
            done.signal()
        }
        store.execute(query)
        guard done.wait(timeout: .now() + 15) == .success else { throw timeoutError(type.identifier) }
        let (stats, error) = result.value
        if let error { throw error }
        return stats ?? []
    }

    static func activitySummaries(_ predicate: NSPredicate) throws -> [HKActivitySummary] {
        let result = HealthSlot<(summaries: [HKActivitySummary]?, error: Error?)>((nil, nil))
        let done = DispatchSemaphore(value: 0)
        let query = HKActivitySummaryQuery(predicate: predicate) { _, summaries, error in
            result.value = (summaries, error)
            done.signal()
        }
        store.execute(query)
        guard done.wait(timeout: .now() + 15) == .success else { throw timeoutError("activity summary") }
        let (summaries, error) = result.value
        if let error { throw error }
        return summaries ?? []
    }

    /// Sum of `type` over the range in `unit`; 0 when there are no samples.
    static func sum(_ type: HKQuantityType, unit: HKUnit, from start: Date?, to end: Date?) throws -> Double {
        let result = HealthSlot<(total: Double, error: Error?)>((0, nil))
        let done = DispatchSemaphore(value: 0)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, statistics, error in
            if let error {
                result.value = (0, error)
            } else if let sum = statistics?.sumQuantity(), sum.is(compatibleWith: unit) {
                // Never convert blind: a unit mismatch raises inside the callback.
                result.value = (sum.doubleValue(for: unit), nil)
            }
            done.signal()
        }
        store.execute(query)
        guard done.wait(timeout: .now() + 15) == .success else { throw timeoutError(type.identifier) }
        let (total, error) = result.value
        if let error { throw error }
        return total
    }

    // MARK: - Arguments and output

    /// `--today`, else `--days N` (N <= 0 means 7), else `--start`/`--end`
    /// (defaults: the last 24 hours). Unparseable dates come back nil.
    static func dateRange(_ call: NativeToolCall) -> (start: Date?, end: Date?) {
        let calendar = Calendar.current
        if call.has("--today") {
            let start = calendar.startOfDay(for: Date())
            return (start, calendar.date(byAdding: .day, value: 1, to: start))
        }
        if let daysText = call.value("--days") {
            var days = (daysText as NSString).integerValue
            if days <= 0 { days = 7 }
            return (calendar.startOfDay(for: Date(timeIntervalSinceNow: -Double(days) * 86_400)), Date())
        }
        let start: Date? = if let text = call.value("--start") { NativeTool.parseDate(text) } else { Date(timeIntervalSinceNow: -86_400) }
        let end: Date? = if let text = call.value("--end") { NativeTool.parseDate(text) } else { Date() }
        return (start, end)
    }

    /// `--limit` read like `-[NSString integerValue]`, as an unsigned count:
    /// garbage is 0 (no limit) and a negative value is effectively unlimited.
    static func limit(_ call: NativeToolCall, default fallback: UInt = defaultLimit) -> UInt {
        call.value("--limit").map { UInt(bitPattern: ($0 as NSString).integerValue) } ?? fallback
    }

    static func format(_ date: Date?) -> String { date.map(NativeTool.format) ?? "" }

    static func range(_ start: Date?, _ end: Date?) -> [String: Any] {
        ["start": format(start), "end": format(end)]
    }

    static func source(_ sample: HKSample) -> String { sample.sourceRevision.source.name }

    /// Four decimals: no double-representation noise, but enough precision for
    /// metrics like body fat (GH#66).
    static func round4(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }

    /// Adds `_warning`, `total_available` and `truncated` when --limit cut the results.
    static func addTruncationWarning(_ data: inout [String: Any], returned: Int, total: UInt) {
        guard total > UInt(returned) else { return }
        data["_warning"] = "Results truncated by --limit. Returned \(returned) of \(total) total records. Use a larger --limit to retrieve more data."
        data["total_available"] = total
        data["truncated"] = true
    }

    /// Runs `body`, catching an Objective-C exception (Swift can't). Returns the
    /// exception's name and reason when one was raised.
    static func catchObjCException(_ body: () -> Void) -> (name: String, reason: String?)? {
        var description: NSString?
        guard !SenkoCatchObjCException(body, &description) else { return nil }
        // SenkoCatchObjCException describes it as "<name>: <reason or (no reason)>".
        let text = (description as String?) ?? ""
        guard let separator = text.range(of: ": ") else { return (text, nil) }
        let reason = String(text[separator.upperBound...])
        return (String(text[..<separator.lowerBound]), reason == "(no reason)" ? nil : reason)
    }

    /// `-[NSObject integerValue]` for a metadata value (NSNumber or NSString).
    static func integerValue(_ value: Any) -> Int {
        switch value {
        case let number as NSNumber: return number.intValue
        case let text as String: return (text as NSString).integerValue
        default: return 0
        }
    }
    #endif
}

#if !targetEnvironment(macCatalyst)
/// A value written by a HealthKit callback and read by the waiting thread.
final class HealthSlot<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
#endif
