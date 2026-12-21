#if !targetEnvironment(macCatalyst)
import HealthKit

/// Single-metric reads: daily sums, sample lists, sleep, cadence and the
/// activity rings summary.
extension HealthTool {

    // MARK: - Daily sums

    struct DailySums {
        let stats: [HKStatistics]
        let start: Date?
        let end: Date?
    }

    /// One cumulative-sum bucket per day over the requested range.
    static func dailySums(_ call: NativeToolCall, _ type: HKQuantityType) throws -> DailySums {
        let (start, end) = dateRange(call)
        // An unparseable --start/--end is nil; HealthKit can't take a nil anchor
        // or bound, so query the default range instead.
        let from = start ?? Date(timeIntervalSinceNow: -86_400), to = end ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let stats = try statistics(type, predicate, options: .cumulativeSum, anchor: Calendar.current.startOfDay(for: from),
                                   interval: DateComponents(day: 1), from: from, to: to)
        return DailySums(stats: stats, start: start, end: end)
    }

    static func steps(_ call: NativeToolCall) -> Int32 {
        let type = HKQuantityType(.stepCount)
        if let exit = requireAccess(call, "steps", read: [type]) { return exit }
        let daily: DailySums
        do { daily = try dailySums(call, type) } catch { return failRead(call, "steps", "step count", error) }
        var total = 0.0
        let days = daily.stats.map { stat -> [String: Any] in
            let steps = stat.sumQuantity()?.doubleValue(for: .count()) ?? 0
            total += steps
            return ["date": NativeTool.format(stat.startDate), "steps": Int(steps)]
        }
        return call.ok("steps", ["days": days, "total": Int(total), "range": range(daily.start, daily.end)])
    }

    static func elevation(_ call: NativeToolCall) -> Int32 {
        let type = HKQuantityType(.flightsClimbed)
        if let exit = requireAccess(call, "elevation", read: [type]) { return exit }
        let daily: DailySums
        do { daily = try dailySums(call, type) } catch { return failRead(call, "elevation", "flights climbed", error) }
        var total = 0.0
        let days = daily.stats.map { stat -> [String: Any] in
            let flights = stat.sumQuantity()?.doubleValue(for: .count()) ?? 0
            total += flights
            // About 3 m per flight of stairs.
            return ["date": NativeTool.format(stat.startDate), "flights_climbed": Int(flights),
                    "approx_elevation_m": (flights * 3 * 10).rounded() / 10]
        }
        return call.ok("elevation", [
            "days": days,
            "total_flights": Int(total),
            "total_approx_elevation_m": (total * 3 * 10).rounded() / 10,
            "range": range(daily.start, daily.end),
        ])
    }

    static func basalEnergy(_ call: NativeToolCall) -> Int32 {
        let type = HKQuantityType(.basalEnergyBurned)
        if let exit = requireAccess(call, "basal-energy", read: [type]) { return exit }
        let daily: DailySums
        do { daily = try dailySums(call, type) } catch { return failRead(call, "basal-energy", "basal energy", error) }
        var total = 0.0
        let days = daily.stats.map { stat -> [String: Any] in
            let kcal = stat.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
            total += kcal
            return ["date": NativeTool.format(stat.startDate), "basal_kcal": (kcal * 10).rounded() / 10]
        }
        return call.ok("basal-energy", ["days": days, "total": (total * 10).rounded() / 10, "range": range(daily.start, daily.end)])
    }

    static func nutrition(_ call: NativeToolCall) -> Int32 {
        let typeName = call.value("--type") ?? "calories"
        guard let kind = quantityKind(typeName), kind.id.rawValue.hasPrefix("HKQuantityTypeIdentifierDietary") else {
            _ = call.help(help)
            return call.usage("nutrition", "Invalid --type. See 'apple-healthkit --help' for the full nutrition list.")
        }
        let type = HKQuantityType(kind.id)
        if let exit = requireAccess(call, "nutrition", read: [type]) { return exit }
        let daily: DailySums
        do { daily = try dailySums(call, type) } catch { return failRead(call, "nutrition", typeName, error) }
        let scale = kind.scale == 0 ? 1 : kind.scale
        var total = 0.0
        let samples = daily.stats.map { stat -> [String: Any] in
            let value = (stat.sumQuantity()?.doubleValue(for: kind.unit)).map { $0 * scale } ?? 0
            total += value
            return ["date": NativeTool.format(stat.startDate), "value": round4(value)]
        }
        return call.ok("nutrition", [
            "type": typeName,
            "total": round4(total),
            "unit": kind.label,
            "samples": samples,
            "range": range(daily.start, daily.end),
        ])
    }

    // MARK: - Sample lists

    /// Newest-first samples of one quantity type, capped by --limit, with a
    /// truncation warning when the cap was hit.
    static func listSamples(_ call: NativeToolCall, _ action: String, what: String, type identifier: HKQuantityTypeIdentifier,
                            item: (HKQuantitySample) -> [String: Any]) -> Int32 {
        let type = HKQuantityType(identifier)
        if let exit = requireAccess(call, action, read: [type]) { return exit }
        let (start, end) = dateRange(call)
        let cap = limit(call)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples: [HKSample]
        do { samples = try querySamples(type, predicate, limit: cap, sort: newestFirst) } catch {
            return failRead(call, action, what, error)
        }
        let items = samples.compactMap { $0 as? HKQuantitySample }.map(item)
        var data: [String: Any] = ["samples": items, "count": items.count, "range": range(start, end)]
        if UInt(items.count) >= cap {
            addTruncationWarning(&data, returned: items.count, total: countSamples(type, predicate))
        }
        return call.ok(action, data)
    }

    static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())

    static func heartRate(_ call: NativeToolCall) -> Int32 {
        listSamples(call, "heart-rate", what: "heart rate", type: .heartRate) { sample in
            ["date": NativeTool.format(sample.startDate),
             "bpm": sample.quantity.doubleValue(for: beatsPerMinute).rounded(),
             "source": source(sample)]
        }
    }

    static func restingHeartRate(_ call: NativeToolCall) -> Int32 {
        listSamples(call, "resting-heart-rate", what: "resting heart rate", type: .restingHeartRate) { sample in
            ["date": NativeTool.format(sample.startDate),
             "bpm": sample.quantity.doubleValue(for: beatsPerMinute).rounded(),
             "source": source(sample)]
        }
    }

    static func vo2Max(_ call: NativeToolCall) -> Int32 {
        let unit = HKUnit.literUnit(with: .milli).unitDivided(by: .gramUnit(with: .kilo)).unitDivided(by: .minute())
        return listSamples(call, "vo2-max", what: "VO2 max", type: .vo2Max) { sample in
            ["date": NativeTool.format(sample.startDate),
             "ml_kg_min": round4(sample.quantity.doubleValue(for: unit)),
             "source": source(sample)]
        }
    }

    static func weight(_ call: NativeToolCall) -> Int32 {
        listSamples(call, "weight", what: "body mass", type: .bodyMass) { sample in
            ["date": NativeTool.format(sample.startDate),
             "kg": round4(sample.quantity.doubleValue(for: .gramUnit(with: .kilo))),
             "lbs": round4(sample.quantity.doubleValue(for: .pound())),
             "source": source(sample)]
        }
    }

    static func bloodOxygen(_ call: NativeToolCall) -> Int32 {
        listSamples(call, "blood-oxygen", what: "blood oxygen", type: .oxygenSaturation) { sample in
            ["date": NativeTool.format(sample.startDate),
             "percentage": round4(sample.quantity.doubleValue(for: .percent()) * 100),
             "source": source(sample)]
        }
    }

    static func bloodGlucose(_ call: NativeToolCall) -> Int32 {
        let mgPerDeciliter = HKUnit(from: "mg/dL")
        let mmolPerLiter = HKUnit.moleUnit(with: .milli, molarMass: HKUnitMolarMassBloodGlucose).unitDivided(by: .liter())
        return listSamples(call, "blood-glucose", what: "blood glucose", type: .bloodGlucose) { sample in
            var item: [String: Any] = [
                "date": NativeTool.format(sample.startDate),
                "mg_dl": round4(sample.quantity.doubleValue(for: mgPerDeciliter)),
                "mmol_l": round4(sample.quantity.doubleValue(for: mmolPerLiter)),
                "source": source(sample),
            ]
            if let mealTime = sample.metadata?[HKMetadataKeyBloodGlucoseMealTime] {
                item["meal_time"] = integerValue(mealTime) == 1 ? "preprandial" : "postprandial"
            }
            return item
        }
    }

    static func hrv(_ call: NativeToolCall) -> Int32 {
        listSamples(call, "hrv", what: "HRV", type: .heartRateVariabilitySDNN) { sample in
            ["date": NativeTool.format(sample.startDate),
             "ms": round4(sample.quantity.doubleValue(for: .secondUnit(with: .milli))),
             "source": source(sample)]
        }
    }

    // MARK: - Sleep

    static func sleep(_ call: NativeToolCall) -> Int32 {
        let type = HKCategoryType(.sleepAnalysis)
        if let exit = requireAccess(call, "sleep", read: [type]) { return exit }
        let (start, end) = dateRange(call)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples: [HKSample]
        do {
            samples = try querySamples(type, predicate, limit: UInt(HKObjectQueryNoLimit),
                                       sort: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)])
        } catch {
            return failRead(call, "sleep", "sleep", error)
        }
        let items = samples.compactMap { $0 as? HKCategorySample }.map { sample -> [String: Any] in
            let value = switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .inBed: "inBed"
            case .asleepCore: "asleepCore"
            case .asleepDeep: "asleepDeep"
            case .asleepREM: "asleepREM"
            case .awake: "awake"
            default: "asleep"
            }
            return [
                "start": NativeTool.format(sample.startDate),
                "end": NativeTool.format(sample.endDate),
                "value": value,
                "source": source(sample),
                "duration_hours": (sample.endDate.timeIntervalSince(sample.startDate) / 3600 * 100).rounded() / 100,
            ]
        }
        return call.ok("sleep", ["samples": items, "count": items.count, "range": range(start, end)])
    }

    // MARK: - Cadence

    static func cadence(_ call: NativeToolCall) -> Int32 {
        let speedType = HKQuantityType(.walkingSpeed)
        let stepLengthType = HKQuantityType(.walkingStepLength)
        let read: Set<HKObjectType> = [speedType, stepLengthType, HKQuantityType(.runningStrideLength), HKQuantityType(.stepCount)]
        if let exit = requireAccess(call, "cadence", read: read) { return exit }
        let (start, end) = dateRange(call)
        let cap = limit(call)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)

        // Either read failing leaves the answer incomplete, so fail the command.
        let speeds: [HKSample], stepLengths: [HKSample]
        do { speeds = try querySamples(speedType, predicate, limit: cap, sort: newestFirst) } catch {
            return failRead(call, "cadence", "walking speed", error)
        }
        do { stepLengths = try querySamples(stepLengthType, predicate, limit: cap, sort: newestFirst) } catch {
            return failRead(call, "cadence", "step length", error)
        }
        let kmPerHour = HKUnit.meterUnit(with: .kilo).unitDivided(by: .hour())
        let walking = speeds.compactMap { $0 as? HKQuantitySample }.map { sample -> [String: Any] in
            ["date": NativeTool.format(sample.startDate),
             "type": "walking",
             "walking_speed_kmh": round4(sample.quantity.doubleValue(for: kmPerHour)),
             "source": source(sample)]
        }
        let lengths = stepLengths.compactMap { $0 as? HKQuantitySample }.map { sample -> [String: Any] in
            ["date": NativeTool.format(sample.startDate),
             "step_length_cm": round4(sample.quantity.doubleValue(for: .meterUnit(with: .centi))),
             "source": source(sample)]
        }
        return call.ok("cadence", [
            "walking_speed": walking,
            "step_length": lengths,
            "count": walking.count + lengths.count,
            "range": range(start, end),
        ])
    }

    // MARK: - Summary (activity rings)

    static func summary(_ call: NativeToolCall) -> Int32 {
        if let exit = requireAccess(call, "summary", read: [HKObjectType.activitySummaryType()]) { return exit }
        var days = call.value("--days").map { ($0 as NSString).integerValue } ?? 7
        if days <= 0 { days = 7 }
        if call.has("--today") { days = 1 }
        let calendar = Calendar.current
        let requested: (start: Date?, end: Date?) = call.value("--start") != nil || call.value("--end") != nil
            ? dateRange(call)
            : (calendar.startOfDay(for: Date(timeIntervalSinceNow: -Double(days) * 86_400)), Date())
        // HealthKit raises on nil date components.
        let start = requested.start ?? calendar.startOfDay(for: Date(timeIntervalSinceNow: -7 * 86_400))
        let end = requested.end ?? Date()

        var startComponents = calendar.dateComponents([.year, .month, .day], from: start)
        startComponents.calendar = calendar
        var endComponents = calendar.dateComponents([.year, .month, .day], from: end)
        endComponents.calendar = calendar
        var predicate: NSPredicate?
        if let exception = catchObjCException({
            predicate = HKQuery.predicate(forActivitySummariesBetweenStart: startComponents, end: endComponents)
        }) {
            return call.usage("summary", "Invalid date range: \(exception.reason ?? "(null)")")
        }

        let summaries: [HKActivitySummary]
        do { summaries = try activitySummaries(predicate!) } catch {
            return failRead(call, "summary", "activity summary", error)
        }
        let items = summaries.map { summary -> [String: Any] in
            let date = calendar.date(from: summary.dateComponents(for: calendar))
            return [
                "date": date.map(NativeTool.format) ?? "",
                "active_calories": summary.activeEnergyBurned.doubleValue(for: .kilocalorie()).rounded(),
                "exercise_minutes": summary.appleExerciseTime.doubleValue(for: .minute()).rounded(),
                "stand_hours": summary.appleStandHours.doubleValue(for: .count()).rounded(),
                "move_goal": summary.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie()).rounded(),
                "exercise_goal": summary.appleExerciseTimeGoal.doubleValue(for: .minute()).rounded(),
                "stand_goal": summary.appleStandHoursGoal.doubleValue(for: .count()).rounded(),
            ]
        }
        return call.ok("summary", ["summaries": items, "count": items.count, "range": range(start, end)])
    }
}
#endif
