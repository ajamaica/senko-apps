#if !targetEnvironment(macCatalyst)
import HealthKit

/// `workouts`: completed workouts with their totals and metadata.
extension HealthTool {

    static func workouts(_ call: NativeToolCall) -> Int32 {
        let type = HKObjectType.workoutType()
        if let exit = requireAccess(call, "workouts", read: [type]) { return exit }
        let (start, end) = dateRange(call)
        let cap = limit(call)
        let typeFilter = call.value("--type")
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples: [HKSample]
        do { samples = try querySamples(type, predicate, limit: UInt(HKObjectQueryNoLimit), sort: newestFirst) } catch {
            return failRead(call, "workouts", "workout", error)
        }

        // The filter applies before --limit, so keep counting past the cap for
        // the truncation warning.
        var items: [[String: Any]] = []
        var totalMatching: UInt = 0
        for workout in samples.compactMap({ $0 as? HKWorkout }) {
            let typeName = activityName(workout.workoutActivityType)
            if let typeFilter, !typeName.localizedCaseInsensitiveContains(typeFilter) { continue }
            totalMatching += 1
            if UInt(items.count) >= cap { continue }
            items.append(item(for: workout, typeName: typeName))
        }

        var data: [String: Any] = ["workouts": items, "count": items.count, "range": range(start, end)]
        addTruncationWarning(&data, returned: items.count, total: totalMatching)
        return call.ok("workouts", data)
    }

    private static func item(for workout: HKWorkout, typeName: String) -> [String: Any] {
        let totals = workout as LegacyWorkoutTotals
        let calories = totals.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0
        let distanceKm = totals.totalDistance?.doubleValue(for: .meterUnit(with: .kilo)) ?? 0
        let strokes = totals.totalSwimmingStrokeCount?.doubleValue(for: .count()) ?? 0
        let flights = totals.totalFlightsClimbed?.doubleValue(for: .count()) ?? 0

        var item: [String: Any] = [
            "start": NativeTool.format(workout.startDate),
            "end": NativeTool.format(workout.endDate),
            "type": typeName,
            "duration_minutes": (workout.duration / 60 * 10).rounded() / 10,
            "calories": calories.rounded(),
            "distance_km": (distanceKm * 100).rounded() / 100,
            "source": source(workout),
        ]
        if strokes > 0 { item["swimming_strokes"] = Int(strokes) }
        if flights > 0 { item["flights_climbed"] = Int(flights) }

        let meta = workout.metadata ?? [:]
        func quantity(_ key: String) -> HKQuantity? { meta[key] as? HKQuantity }
        if let speed = quantity(HKMetadataKeyAverageSpeed) {
            let kmh = speed.doubleValue(for: .meter().unitDivided(by: .second())) * 3.6
            item["avg_speed_kmh"] = (kmh * 100).rounded() / 100
        }
        if let indoor = meta[HKMetadataKeyIndoorWorkout] { item["indoor"] = indoor }
        if let location = meta[HKMetadataKeySwimmingLocationType] {
            let raw = integerValue(location)
            item["swimming_location"] = raw == 1 ? "pool" : raw == 2 ? "open_water" : "unknown"
        }
        if let lap = quantity(HKMetadataKeyLapLength) { item["lap_length_m"] = lap.doubleValue(for: .meter()) }
        if let temperature = quantity(HKMetadataKeyWeatherTemperature) {
            item["weather_temp_c"] = (temperature.doubleValue(for: .degreeCelsius()) * 10).rounded() / 10
        }
        if let humidity = quantity(HKMetadataKeyWeatherHumidity) {
            item["weather_humidity_pct"] = (humidity.doubleValue(for: .percent()) * 100).rounded()
        }
        if let ascended = quantity("HKElevationAscended") {
            item["elevation_ascended_m"] = (ascended.doubleValue(for: .meter()) * 10).rounded() / 10
        }
        if let descended = quantity("HKElevationDescended") {
            item["elevation_descended_m"] = (descended.doubleValue(for: .meter()) * 10).rounded() / 10
        }
        return item
    }

    static func activityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "Running"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .hiking: "Hiking"
        case .yoga: "Yoga"
        case .functionalStrengthTraining: "Strength Training"
        case .traditionalStrengthTraining: "Traditional Strength Training"
        case .crossTraining: "Cross Training"
        case .elliptical: "Elliptical"
        case .rowing: "Rowing"
        case .stairClimbing: "Stair Climbing"
        case .highIntensityIntervalTraining: "HIIT"
        case .dance: "Dance"
        case .pilates: "Pilates"
        case .martialArts: "Martial Arts"
        case .tennis: "Tennis"
        case .badminton: "Badminton"
        case .basketball: "Basketball"
        case .soccer: "Soccer"
        case .golf: "Golf"
        case .cooldown: "Cooldown"
        case .coreTraining: "Core Training"
        case .mixedCardio: "Mixed Cardio"
        default: "Workout(\(type.rawValue))"
        }
    }
}

/// The workout totals deprecated in iOS 18 in favour of `statistics(for:)`.
/// Read through a protocol so the output keeps its exact source without a
/// deprecation warning at every use.
private protocol LegacyWorkoutTotals {
    var totalEnergyBurned: HKQuantity? { get }
    var totalDistance: HKQuantity? { get }
    var totalSwimmingStrokeCount: HKQuantity? { get }
    var totalFlightsClimbed: HKQuantity? { get }
}

extension HKWorkout: LegacyWorkoutTotals {}
#endif
