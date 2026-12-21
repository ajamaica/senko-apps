#if !targetEnvironment(macCatalyst)
import HealthKit

/// `dashboard [--days N] [--block]`: reads every dashboard metric, then
/// `HealthDashboardBuilder` normalizes them into the ```health block contract
/// (src/shared/blocks/health/README.md). A metric that can't be read is
/// omitted, never fatal.
extension HealthTool {

    private struct DashboardSpec {
        let key: HealthMetricKey
        let type: HKQuantityTypeIdentifier
        let unit: HKUnit
        let cumulative: Bool
    }

    static func dashboard(_ call: NativeToolCall) -> Int32 {
        var days = 7
        if let text = call.value("--days") {
            let scanner = Scanner(string: text)
            guard let parsed = scanner.scanInt(), scanner.isAtEnd, (1...31).contains(parsed) else {
                return call.usage("dashboard", "--days must be a whole number from 1 to 31")
            }
            days = parsed
        }
        let includeBlock = call.has("--block")

        let bpm = HKUnit.count().unitDivided(by: .minute())
        // Keys and units are the health block contract.
        let specs = [
            DashboardSpec(key: .steps, type: .stepCount, unit: .count(), cumulative: true),
            DashboardSpec(key: .activeEnergy, type: .activeEnergyBurned, unit: .kilocalorie(), cumulative: true),
            DashboardSpec(key: .exerciseMinutes, type: .appleExerciseTime, unit: .minute(), cumulative: true),
            DashboardSpec(key: .restingHeartRate, type: .restingHeartRate, unit: bpm, cumulative: false),
            DashboardSpec(key: .heartRate, type: .heartRate, unit: bpm, cumulative: false),
            DashboardSpec(key: .hrv, type: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), cumulative: false),
            DashboardSpec(key: .weight, type: .bodyMass, unit: .gramUnit(with: .kilo), cumulative: false),
        ]
        let sleepType = HKCategoryType(.sleepAnalysis)
        var read: Set<HKObjectType> = [sleepType, HKObjectType.activitySummaryType()]
        for spec in specs { read.insert(HKQuantityType(spec.type)) }
        if let exit = requireAccess(call, "dashboard", read: read) { return exit }

        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        var input = HealthDashboardInput(days: days, now: now)
        for spec in specs {
            let type = HKQuantityType(spec.type)
            do {
                input.daily[spec.key] = try dailyBuckets(type, unit: spec.unit, cumulative: spec.cumulative, from: start, to: end)
            } catch {
                let nsError = error as NSError
                logger.error("[dashboard] \(spec.key.rawValue) read failed: domain=\(nsError.domain) code=\(nsError.code)")
                input.failed.insert(spec.key)
                continue
            }
            if !spec.cumulative, let value = latestValue(type, unit: spec.unit, from: start, to: end) {
                input.latest[spec.key] = value
            }
        }

        // The sleep of day D counts from 18:00 on D-1, so also read the evening before `start`.
        let sleepFrom = calendar.date(byAdding: .hour, value: -12, to: start)
        let sleepPredicate = HKQuery.predicateForSamples(withStart: sleepFrom, end: end, options: [])
        if let samples = try? querySamples(sleepType, sleepPredicate, limit: UInt(HKObjectQueryNoLimit), sort: nil) {
            let asleep: Set<HKCategoryValueSleepAnalysis> = [.asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM]
            input.asleep = samples.compactMap { $0 as? HKCategorySample }
                .filter { HKCategoryValueSleepAnalysis(rawValue: $0.value).map(asleep.contains) ?? false }
                .compactMap { $0.endDate > $0.startDate ? DateInterval(start: $0.startDate, end: $0.endDate) : nil }
        } else {
            input.failed.insert(.sleepHours)
        }

        input.rings = todayRings(calendar: calendar, now: now)
        let data = HealthDashboardBuilder.build(input, calendar: calendar).output(includeBlock: includeBlock)
        return call.ok("dashboard", data)
    }

    /// Daily statistics buckets in `unit`; buckets without data are skipped.
    private static func dailyBuckets(_ type: HKQuantityType, unit: HKUnit, cumulative: Bool,
                                     from start: Date, to end: Date) throws -> [HealthBucket] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let stats = try statistics(type, predicate, options: cumulative ? .cumulativeSum : .discreteAverage,
                                   anchor: start, interval: DateComponents(day: 1), from: start, to: end)
        return stats.compactMap { stat in
            // Never convert blind: a unit mismatch raises.
            guard let quantity = cumulative ? stat.sumQuantity() : stat.averageQuantity(),
                  quantity.is(compatibleWith: unit) else { return nil }
            return HealthBucket(day: stat.startDate, value: quantity.doubleValue(for: unit))
        }
    }

    /// The most recent sample's value; nil when there is none or the read failed.
    private static func latestValue(_ type: HKQuantityType, unit: HKUnit, from start: Date, to end: Date) -> Double? {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        guard let sample = (try? querySamples(type, predicate, limit: 1, sort: newestFirst))?.first as? HKQuantitySample,
              sample.quantity.is(compatibleWith: unit) else { return nil }
        return sample.quantity.doubleValue(for: unit)
    }

    /// Today's activity rings; a failed read only drops the rings.
    private static func todayRings(calendar: Calendar, now: Date) -> HealthRings? {
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.calendar = calendar
        var predicate: NSPredicate?
        _ = catchObjCException {
            predicate = HKQuery.predicate(forActivitySummariesBetweenStart: components, end: components)
        }
        guard let predicate, let summary = (try? activitySummaries(predicate))?.last else { return nil }
        let kcal = HKUnit.kilocalorie(), minutes = HKUnit.minute(), count = HKUnit.count()
        return HealthRings(
            move: HealthRing(value: summary.activeEnergyBurned.doubleValue(for: kcal),
                             goal: summary.activeEnergyBurnedGoal.doubleValue(for: kcal)),
            exercise: HealthRing(value: summary.appleExerciseTime.doubleValue(for: minutes),
                                 goal: summary.appleExerciseTimeGoal.doubleValue(for: minutes)),
            stand: HealthRing(value: summary.appleStandHours.doubleValue(for: count),
                              goal: summary.appleStandHoursGoal.doubleValue(for: count)))
    }
}
#endif
