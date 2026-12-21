#if !targetEnvironment(macCatalyst)
import HealthKit

/// The quantity and category type registries behind `types`, `log`, `delete`,
/// `nutrition` and `batch`, and the `types` command itself.
extension HealthTool {

    struct QuantityKind {
        let id: HKQuantityTypeIdentifier
        let unit: HKUnit
        /// Unit shown to callers.
        let label: String
        /// Input is divided by this before storing and stored values are
        /// multiplied by it when read back: water mL→L is 1000; percent is 100
        /// because `HKUnit.percent()` stores 0–1.
        let scale: Double
        /// One line shown by `types` so an LLM can pick the right name.
        let desc: String
    }

    struct CategoryKind {
        let id: HKCategoryTypeIdentifier
        let group: String
        /// Logged with --start/--end instead of --date.
        let durationBased: Bool
        /// Accepted --value names in order (a number picks by index) and the
        /// HealthKit value each stores; nil means --value is a raw integer.
        let options: [CategoryOption]?
        /// Extra accepted names (lowercased) that aren't listed in `types`.
        var aliases: [String: CategoryOption.Stored] = [:]
        let desc: String

        /// Accepted --value names, as `types` lists them.
        var values: [String]? { options?.map(\.name) }
    }

    struct CategoryOption {
        enum Stored: Equatable {
            /// The HKCategoryValue* raw value saved for this name.
            case value(Int)
            /// HealthKit can't record this (the type only records occurrences).
            case rejected(String)
        }
        let name: String
        let stored: Stored

        init(_ name: String, _ raw: Int) { self.name = name; stored = .value(raw) }
        init(_ name: String, rejected reason: String) { self.name = name; stored = .rejected(reason) }
    }

    static func quantityKind(_ name: String) -> QuantityKind? { quantityKinds[name.lowercased()] }
    static func categoryKind(_ name: String) -> CategoryKind? { categoryKinds[name.lowercased()] }

    static let quantityNames = quantityKinds.keys.sorted()
    static let categoryNames = categoryKinds.keys.sorted()

    private static let quantityKinds: [String: QuantityKind] = {
        let count = HKUnit.count()
        let kg = HKUnit.gramUnit(with: .kilo)
        let g = HKUnit.gram()
        let mg = HKUnit.gramUnit(with: .milli)
        let mcg = HKUnit.gramUnit(with: .micro)
        let cm = HKUnit.meterUnit(with: .centi)
        let m = HKUnit.meter()
        let km = HKUnit.meterUnit(with: .kilo)
        let liter = HKUnit.liter()
        let kcal = HKUnit.kilocalorie()
        let degC = HKUnit.degreeCelsius()
        let mmHg = HKUnit.millimeterOfMercury()
        let percent = HKUnit.percent()
        let minute = HKUnit.minute()
        let bpm = count.unitDivided(by: minute)
        let perMinute = count.unitDivided(by: minute)
        let litersPerMinute = liter.unitDivided(by: minute)
        let kmPerHour = km.unitDivided(by: .hour())
        let metersPerSecond = m.unitDivided(by: .second())
        let watt = HKUnit.watt()
        let ms = HKUnit.secondUnit(with: .milli)
        let iu = HKUnit.internationalUnit()
        let microsiemens = HKUnit(from: "mcS")
        let dBA = HKUnit.decibelAWeightedSoundPressureLevel()
        func q(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ label: String, _ scale: Double, _ desc: String) -> QuantityKind {
            QuantityKind(id: id, unit: unit, label: label, scale: scale, desc: desc)
        }
        return [
            "weight": q(.bodyMass, kg, "kg", 1, "Body weight (mass)."),
            "height": q(.height, cm, "cm", 1, "Body height."),
            "bmi": q(.bodyMassIndex, count, "count", 1, "Body Mass Index (kg/m²) — dimensionless."),
            "body-fat": q(.bodyFatPercentage, percent, "%", 100, "Body fat percentage (0–100)."),
            "lean-body-mass": q(.leanBodyMass, kg, "kg", 1, "Lean body mass (kg) — body weight minus fat mass."),
            "waist-circumference": q(.waistCircumference, cm, "cm", 1, "Waist circumference."),
            "heart-rate": q(.heartRate, bpm, "bpm", 1, "Heart rate (beats per minute)."),
            "blood-pressure-systolic": q(.bloodPressureSystolic, mmHg, "mmHg", 1, "Systolic blood pressure (top number, mmHg)."),
            "blood-pressure-diastolic": q(.bloodPressureDiastolic, mmHg, "mmHg", 1, "Diastolic blood pressure (bottom number, mmHg)."),
            "body-temperature": q(.bodyTemperature, degC, "°C", 1, "Body temperature (°C)."),
            "basal-body-temperature": q(.basalBodyTemperature, degC, "°C", 1, "Basal body temperature taken at rest — used in fertility tracking."),
            "oxygen-saturation": q(.oxygenSaturation, percent, "%", 100, "Peripheral oxygen saturation (SpO2, 0–100)."),
            "respiratory-rate": q(.respiratoryRate, perMinute, "/min", 1, "Respiratory rate (breaths per minute)."),
            "blood-glucose": q(.bloodGlucose, HKUnit(from: "mg/dL"), "mg/dL", 1, "Blood glucose concentration (mg/dL)."),
            "blood-alcohol": q(.bloodAlcoholContent, percent, "%", 100, "Blood alcohol content (BAC) as a percentage."),
            "electrodermal-activity": q(.electrodermalActivity, microsiemens, "μS", 1, "Electrodermal activity / galvanic skin response (μS)."),
            "peripheral-perfusion-index": q(.peripheralPerfusionIndex, percent, "%", 100, "Peripheral perfusion index from a pulse oximeter (strength of pulse)."),
            "atrial-fibrillation-burden": q(.atrialFibrillationBurden, percent, "%", 100, "Percentage of time AFib was detected over the measurement period."),
            "resting-heart-rate": q(.restingHeartRate, bpm, "bpm", 1, "Resting heart rate — average heart rate while inactive."),
            "walking-heart-rate-average": q(.walkingHeartRateAverage, bpm, "bpm", 1, "Average heart rate while walking at a steady pace."),
            "heart-rate-recovery": q(.heartRateRecoveryOneMinute, bpm, "bpm", 1, "One-minute heart rate recovery after exercise (bpm drop)."),
            "vo2-max": q(.vo2Max, HKUnit.literUnit(with: .milli).unitDivided(by: kg.unitMultiplied(by: minute)), "mL/(kg·min)", 1, "VO2 max — maximal oxygen uptake; an aerobic fitness benchmark."),
            "hrv-sdnn": q(.heartRateVariabilitySDNN, ms, "ms", 1, "Heart rate variability (SDNN, ms)."),
            "forced-vital-capacity": q(.forcedVitalCapacity, liter, "L", 1, "Forced vital capacity (FVC) — max air exhaled after deep inhale."),
            "forced-expiratory-volume": q(.forcedExpiratoryVolume1, liter, "L", 1, "FEV1 — air forcibly exhaled in the first second."),
            "inhaler-usage": q(.inhalerUsage, count, "count", 1, "Inhaler puffs used."),
            "peak-expiratory-flow-rate": q(.peakExpiratoryFlowRate, litersPerMinute, "L/min", 1, "Peak expiratory flow rate — fastest exhalation speed."),
            "steps": q(.stepCount, count, "steps", 1, "Steps walked or run (cumulative)."),
            "distance-walking-running": q(.distanceWalkingRunning, km, "km", 1, "Distance walked or run (km)."),
            "distance-cycling": q(.distanceCycling, km, "km", 1, "Distance cycled (km)."),
            "distance-swimming": q(.distanceSwimming, m, "m", 1, "Distance swum (meters)."),
            "distance-wheelchair": q(.distanceWheelchair, m, "m", 1, "Distance moved in a wheelchair (meters)."),
            "distance-downhill-snow": q(.distanceDownhillSnowSports, m, "m", 1, "Distance covered in downhill snow sports (skiing/snowboarding)."),
            "active-energy": q(.activeEnergyBurned, kcal, "kcal", 1, "Active energy burned through movement (kcal)."),
            "basal-energy": q(.basalEnergyBurned, kcal, "kcal", 1, "Basal (resting) energy expenditure (kcal)."),
            "flights-climbed": q(.flightsClimbed, count, "count", 1, "Flights of stairs climbed."),
            "push-count": q(.pushCount, count, "count", 1, "Wheelchair pushes."),
            "swimming-strokes": q(.swimmingStrokeCount, count, "count", 1, "Swimming strokes."),
            "nike-fuel": q(.nikeFuel, count, "NikeFuel", 1, "NikeFuel score (legacy)."),
            "apple-exercise-time": q(.appleExerciseTime, minute, "min", 1, "Apple Exercise Time (green ring) — minutes of brisk activity."),
            "apple-move-time": q(.appleMoveTime, minute, "min", 1, "Apple Move Time (wheelchair users' red-ring metric)."),
            "apple-stand-time": q(.appleStandTime, minute, "min", 1, "Apple Stand Time — minutes spent standing."),
            "walking-step-length": q(.walkingStepLength, cm, "cm", 1, "Average step length while walking."),
            "walking-speed": q(.walkingSpeed, kmPerHour, "km/h", 1, "Walking speed."),
            "walking-asymmetry": q(.walkingAsymmetryPercentage, percent, "%", 100, "Walking asymmetry — % of time gait is uneven."),
            "walking-double-support": q(.walkingDoubleSupportPercentage, percent, "%", 100, "Walking double-support — % with both feet on ground."),
            "walking-steadiness": q(.appleWalkingSteadiness, percent, "%", 100, "Apple Walking Steadiness — gait stability score."),
            "stair-ascent-speed": q(.stairAscentSpeed, metersPerSecond, "m/s", 1, "Speed while ascending stairs."),
            "stair-descent-speed": q(.stairDescentSpeed, metersPerSecond, "m/s", 1, "Speed while descending stairs."),
            "six-minute-walk-test": q(.sixMinuteWalkTestDistance, m, "m", 1, "Distance walked in a 6-minute walk test (cardio/mobility assessment)."),
            "running-ground-contact-time": q(.runningGroundContactTime, ms, "ms", 1, "Time foot is in contact with ground per running step."),
            "running-vertical-oscillation": q(.runningVerticalOscillation, cm, "cm", 1, "Vertical oscillation of torso while running."),
            "running-stride-length": q(.runningStrideLength, cm, "cm", 1, "Average stride length while running."),
            "running-power": q(.runningPower, watt, "W", 1, "Running power output (watts)."),
            "running-speed": q(.runningSpeed, metersPerSecond, "m/s", 1, "Running speed (m/s)."),
            "sleeping-wrist-temperature": q(.appleSleepingWristTemperature, degC, "°C", 1, "Wrist skin temperature deviation measured during sleep (Apple Watch)."),
            "environmental-audio-exposure": q(.environmentalAudioExposure, dBA, "dB(A) SPL", 1, "Ambient sound level exposure (dB A-weighted SPL)."),
            "environmental-sound-reduction": q(.environmentalSoundReduction, dBA, "dB(A) SPL", 1, "Sound reduction provided by headphones/hearing protection."),
            "headphone-audio-exposure": q(.headphoneAudioExposure, dBA, "dB(A) SPL", 1, "Headphone playback exposure (dB A-weighted SPL)."),
            "underwater-depth": q(.underwaterDepth, m, "m", 1, "Current depth underwater (meters)."),
            "water-temperature": q(.waterTemperature, degC, "°C", 1, "Surrounding water temperature (e.g. during dive/swim)."),
            "calories": q(.dietaryEnergyConsumed, kcal, "kcal", 1, "Dietary energy consumed (kcal)."),
            "protein": q(.dietaryProtein, g, "g", 1, "Dietary protein."),
            "carbs": q(.dietaryCarbohydrates, g, "g", 1, "Dietary carbohydrates."),
            "fat": q(.dietaryFatTotal, g, "g", 1, "Total dietary fat."),
            "fat-saturated": q(.dietaryFatSaturated, g, "g", 1, "Saturated fat."),
            "fat-monounsaturated": q(.dietaryFatMonounsaturated, g, "g", 1, "Monounsaturated fat."),
            "fat-polyunsaturated": q(.dietaryFatPolyunsaturated, g, "g", 1, "Polyunsaturated fat."),
            "cholesterol": q(.dietaryCholesterol, mg, "mg", 1, "Dietary cholesterol."),
            "sugar": q(.dietarySugar, g, "g", 1, "Dietary sugar."),
            "fiber": q(.dietaryFiber, g, "g", 1, "Dietary fiber."),
            "sodium": q(.dietarySodium, mg, "mg", 1, "Dietary sodium."),
            "water": q(.dietaryWater, liter, "mL", 1000, "Water intake. Pass --value in milliliters; stored as liters."),
            "caffeine": q(.dietaryCaffeine, mg, "mg", 1, "Caffeine intake."),
            "calcium": q(.dietaryCalcium, mg, "mg", 1, "Calcium."),
            "iron": q(.dietaryIron, mg, "mg", 1, "Iron."),
            "potassium": q(.dietaryPotassium, mg, "mg", 1, "Potassium."),
            "magnesium": q(.dietaryMagnesium, mg, "mg", 1, "Magnesium."),
            "zinc": q(.dietaryZinc, mg, "mg", 1, "Zinc."),
            "selenium": q(.dietarySelenium, mcg, "mcg", 1, "Selenium."),
            "copper": q(.dietaryCopper, mg, "mg", 1, "Copper."),
            "manganese": q(.dietaryManganese, mg, "mg", 1, "Manganese."),
            "chromium": q(.dietaryChromium, mcg, "mcg", 1, "Chromium."),
            "molybdenum": q(.dietaryMolybdenum, mcg, "mcg", 1, "Molybdenum."),
            "phosphorus": q(.dietaryPhosphorus, mg, "mg", 1, "Phosphorus."),
            "iodine": q(.dietaryIodine, mcg, "mcg", 1, "Iodine."),
            "chloride": q(.dietaryChloride, mg, "mg", 1, "Chloride."),
            "biotin": q(.dietaryBiotin, mcg, "mcg", 1, "Biotin (B7)."),
            "folate": q(.dietaryFolate, mcg, "mcg", 1, "Folate (B9)."),
            "niacin": q(.dietaryNiacin, mg, "mg", 1, "Niacin (B3)."),
            "pantothenic-acid": q(.dietaryPantothenicAcid, mg, "mg", 1, "Pantothenic acid (B5)."),
            "riboflavin": q(.dietaryRiboflavin, mg, "mg", 1, "Riboflavin (B2)."),
            "thiamin": q(.dietaryThiamin, mg, "mg", 1, "Thiamin (B1)."),
            "vitamin-a": q(.dietaryVitaminA, mcg, "mcg", 1, "Vitamin A."),
            "vitamin-b6": q(.dietaryVitaminB6, mg, "mg", 1, "Vitamin B6."),
            "vitamin-b12": q(.dietaryVitaminB12, mcg, "mcg", 1, "Vitamin B12."),
            "vitamin-c": q(.dietaryVitaminC, mg, "mg", 1, "Vitamin C."),
            "vitamin-d": q(.dietaryVitaminD, mcg, "mcg", 1, "Vitamin D."),
            "vitamin-e": q(.dietaryVitaminE, mg, "mg", 1, "Vitamin E."),
            "vitamin-k": q(.dietaryVitaminK, mcg, "mcg", 1, "Vitamin K."),
            "alcoholic-beverages": q(.numberOfAlcoholicBeverages, count, "drinks", 1, "Number of alcoholic drinks consumed (1 standard drink units)."),
            "insulin-delivery": q(.insulinDelivery, iu, "IU", 1, "Insulin delivered (international units)."),
            "uv-exposure": q(.uvExposure, count, "index", 1, "UV index exposure."),
            "number-of-times-fallen": q(.numberOfTimesFallen, count, "count", 1, "Number of falls detected."),
            "cycling-power": q(.cyclingPower, watt, "W", 1, "Cycling power output (watts) — iOS 17+."),
            "cycling-cadence": q(.cyclingCadence, perMinute, "rpm", 1, "Cycling cadence (rpm) — iOS 17+."),
            "cycling-speed": q(.cyclingSpeed, kmPerHour, "km/h", 1, "Cycling speed — iOS 17+."),
            "cycling-ftp": q(.cyclingFunctionalThresholdPower, watt, "W", 1, "Cycling Functional Threshold Power (FTP, watts) — iOS 17+."),
            "physical-effort": q(.physicalEffort, HKUnit(from: "kcal/(kg*hr)"), "kcal/(kg·hr)", 1, "Physical effort intensity in METs (kcal/(kg·hr)) — iOS 17+."),
            "time-in-daylight": q(.timeInDaylight, minute, "min", 1, "Time spent in daylight (minutes) — iOS 17+."),
            "distance-cross-country-skiing": q(.distanceCrossCountrySkiing, m, "m", 1, "Distance covered cross-country skiing — iOS 18+."),
            "distance-paddle-sports": q(.distancePaddleSports, m, "m", 1, "Distance in paddle sports (kayak/SUP/canoe) — iOS 18+."),
            "distance-rowing": q(.distanceRowing, m, "m", 1, "Distance rowed — iOS 18+."),
            "distance-skating-sports": q(.distanceSkatingSports, m, "m", 1, "Distance in skating sports (ice/inline) — iOS 18+."),
            "cross-country-skiing-speed": q(.crossCountrySkiingSpeed, metersPerSecond, "m/s", 1, "Cross-country skiing speed (m/s) — iOS 18+."),
            "paddle-sports-speed": q(.paddleSportsSpeed, metersPerSecond, "m/s", 1, "Paddle sports speed (m/s) — iOS 18+."),
            "rowing-speed": q(.rowingSpeed, metersPerSecond, "m/s", 1, "Rowing speed (m/s) — iOS 18+."),
            "sleeping-breathing-disturbances": q(.appleSleepingBreathingDisturbances, count, "count", 1, "Apple Sleeping Breathing Disturbances classification — iOS 18+."),
            "workout-effort": q(.workoutEffortScore, .appleEffortScore(), "score", 1, "User-rated workout effort score (1–10) — iOS 18+."),
            "estimated-workout-effort": q(.estimatedWorkoutEffortScore, .appleEffortScore(), "score", 1, "System-estimated workout effort score (1–10) — iOS 18+."),
        ]
    }()

    private static let categoryKinds: [String: CategoryKind] = {
        typealias O = CategoryOption
        let severity = [
            O("not-present", HKCategoryValueSeverity.notPresent.rawValue),
            O("mild", HKCategoryValueSeverity.mild.rawValue),
            O("moderate", HKCategoryValueSeverity.moderate.rawValue),
            O("severe", HKCategoryValueSeverity.severe.rawValue),
        ]
        // Types whose only HealthKit value is HKCategoryValue.notApplicable: a
        // sample records that the thing happened, so absence isn't loggable.
        let occurrence = [
            O("not-present", rejected: "HealthKit only records that this happened; there is no 'not present' value. Log 'present', or log nothing."),
            O("present", HKCategoryValue.notApplicable.rawValue),
        ]
        // HKCategoryValuePresence types (mood and sleep changes).
        let presence = [
            O("not-present", HKCategoryValuePresence.notPresent.rawValue),
            O("present", HKCategoryValuePresence.present.rawValue),
        ]
        let present = CategoryOption.Stored.value(HKCategoryValuePresence.present.rawValue)
        let bleeding = [
            O("unspecified", HKCategoryValueVaginalBleeding.unspecified.rawValue),
            O("light", HKCategoryValueVaginalBleeding.light.rawValue),
            O("medium", HKCategoryValueVaginalBleeding.medium.rawValue),
            O("heavy", HKCategoryValueVaginalBleeding.heavy.rawValue),
            O("none", HKCategoryValueVaginalBleeding.none.rawValue),
        ]
        // These were presence types before; keep their words working.
        let bleedingAliases: [String: CategoryOption.Stored] = [
            "present": .value(HKCategoryValueVaginalBleeding.unspecified.rawValue),
            "not-present": .value(HKCategoryValueVaginalBleeding.none.rawValue),
        ]
        let testResult = [
            O("negative", HKCategoryValuePregnancyTestResult.negative.rawValue),
            O("positive", HKCategoryValuePregnancyTestResult.positive.rawValue),
            O("indeterminate", HKCategoryValuePregnancyTestResult.indeterminate.rawValue),
        ]
        let progesterone = [
            O("negative", HKCategoryValueProgesteroneTestResult.negative.rawValue),
            O("positive", HKCategoryValueProgesteroneTestResult.positive.rawValue),
            O("indeterminate", HKCategoryValueProgesteroneTestResult.indeterminate.rawValue),
        ]
        func symptom(_ id: HKCategoryTypeIdentifier, _ desc: String) -> CategoryKind {
            CategoryKind(id: id, group: "symptom", durationBased: false, options: severity, desc: desc)
        }
        func category(_ id: HKCategoryTypeIdentifier, _ group: String, _ durationBased: Bool,
                      _ options: [CategoryOption]?, _ desc: String,
                      aliases: [String: CategoryOption.Stored] = [:]) -> CategoryKind {
            CategoryKind(id: id, group: group, durationBased: durationBased, options: options, aliases: aliases, desc: desc)
        }
        return [
            "acne": symptom(.acne, "Acne flare-up severity."),
            "headache": symptom(.headache, "Headache severity."),
            "constipation": symptom(.constipation, "Constipation severity."),
            "heartburn": symptom(.heartburn, "Heartburn / acid reflux severity."),
            "hot-flashes": symptom(.hotFlashes, "Hot flashes severity."),
            "bladder-incontinence": symptom(.bladderIncontinence, "Bladder incontinence severity."),
            "loss-of-taste": symptom(.lossOfTaste, "Loss of taste severity."),
            "nausea": symptom(.nausea, "Nausea severity."),
            "vomiting": symptom(.vomiting, "Vomiting severity."),
            "diarrhea": symptom(.diarrhea, "Diarrhea severity."),
            "abdominal-cramps": symptom(.abdominalCramps, "Abdominal cramps severity."),
            "bloating": symptom(.bloating, "Bloating severity."),
            "fatigue": symptom(.fatigue, "Fatigue severity."),
            "fever": symptom(.fever, "Fever severity (subjective)."),
            "chills": symptom(.chills, "Chills severity."),
            "dizziness": symptom(.dizziness, "Dizziness severity."),
            "chest-tightness": symptom(.chestTightnessOrPain, "Chest tightness or pain severity."),
            "coughing": symptom(.coughing, "Coughing severity."),
            "sore-throat": symptom(.soreThroat, "Sore throat severity."),
            "runny-nose": symptom(.runnyNose, "Runny nose severity."),
            "appetite-changes": category(.appetiteChanges, "symptom", false, [
                O("unspecified", HKCategoryValueAppetiteChanges.unspecified.rawValue),
                O("no-change", HKCategoryValueAppetiteChanges.noChange.rawValue),
                O("decreased", HKCategoryValueAppetiteChanges.decreased.rawValue),
                O("increased", HKCategoryValueAppetiteChanges.increased.rawValue),
            ], "Appetite changes (direction).", aliases: [
                // The severity words it used to take: absent, or changed in an unknown direction.
                "not-present": .value(HKCategoryValueAppetiteChanges.noChange.rawValue),
                "mild": .value(HKCategoryValueAppetiteChanges.unspecified.rawValue),
                "moderate": .value(HKCategoryValueAppetiteChanges.unspecified.rawValue),
                "severe": .value(HKCategoryValueAppetiteChanges.unspecified.rawValue),
            ]),
            "sleep-changes": category(.sleepChanges, "symptom", false, presence, "Sleep pattern changes (present / not present).", aliases: ["mild": present, "moderate": present, "severe": present]),
            "mood-changes": category(.moodChanges, "symptom", false, presence, "Mood changes (present / not present).", aliases: ["mild": present, "moderate": present, "severe": present]),
            "hair-loss": symptom(.hairLoss, "Hair loss severity."),
            "dry-skin": symptom(.drySkin, "Dry skin severity."),
            "night-sweats": symptom(.nightSweats, "Night sweats severity."),
            "pelvic-pain": symptom(.pelvicPain, "Pelvic pain severity."),
            "lower-back-pain": symptom(.lowerBackPain, "Lower-back pain severity."),
            "breast-pain": symptom(.breastPain, "Breast pain severity."),
            "memory-lapse": symptom(.memoryLapse, "Memory lapse severity."),
            "rapid-pounding-heartbeat": symptom(.rapidPoundingOrFlutteringHeartbeat, "Rapid/pounding/fluttering heartbeat severity."),
            "skipped-heartbeat": symptom(.skippedHeartbeat, "Skipped heartbeat severity."),
            "vaginal-dryness": symptom(.vaginalDryness, "Vaginal dryness severity."),
            "loss-of-smell": symptom(.lossOfSmell, "Loss of smell severity."),
            "fainting": symptom(.fainting, "Fainting severity."),
            "generalized-body-ache": symptom(.generalizedBodyAche, "Generalized body ache severity."),
            "shortness-of-breath": symptom(.shortnessOfBreath, "Shortness of breath severity."),
            "sinus-congestion": symptom(.sinusCongestion, "Sinus congestion severity."),
            "wheezing": symptom(.wheezing, "Wheezing severity."),
            "menstrual-flow": category(.menstrualFlow, "menstrual", false, [
                O("unspecified", HKCategoryValueVaginalBleeding.unspecified.rawValue),
                O("light", HKCategoryValueVaginalBleeding.light.rawValue),
                O("medium", HKCategoryValueVaginalBleeding.medium.rawValue),
                O("heavy", HKCategoryValueVaginalBleeding.heavy.rawValue),
            ], "Menstrual flow volume on a given day."),
            "intermenstrual-bleeding": category(.intermenstrualBleeding, "reproductive", false, occurrence, "Spotting / bleeding outside the menstrual period."),
            "persistent-intermenstrual-bleeding": category(.persistentIntermenstrualBleeding, "reproductive", false, occurrence, "Repeated intermenstrual bleeding across multiple cycles."),
            "prolonged-menstrual-periods": category(.prolongedMenstrualPeriods, "reproductive", false, occurrence, "Menstrual period lasting longer than typical."),
            "infrequent-menstrual-cycles": category(.infrequentMenstrualCycles, "reproductive", false, occurrence, "Cycle length longer than typical."),
            "irregular-menstrual-cycles": category(.irregularMenstrualCycles, "reproductive", false, occurrence, "Cycle length variability outside normal range."),
            "ovulation-test": category(.ovulationTestResult, "reproductive", false, [
                O("negative", HKCategoryValueOvulationTestResult.negative.rawValue),
                O("luteinizing-hormone-surge", HKCategoryValueOvulationTestResult.luteinizingHormoneSurge.rawValue),
                O("indeterminate", HKCategoryValueOvulationTestResult.indeterminate.rawValue),
                O("estrogen-surge", HKCategoryValueOvulationTestResult.estrogenSurge.rawValue),
            ], "Ovulation predictor kit test result.",
            aliases: ["positive": .value(HKCategoryValueOvulationTestResult.luteinizingHormoneSurge.rawValue)]),
            "progesterone-test": category(.progesteroneTestResult, "reproductive", false, progesterone, "Progesterone test result (luteal-phase confirmation)."),
            "cervical-mucus": category(.cervicalMucusQuality, "reproductive", false, [
                O("dry", HKCategoryValueCervicalMucusQuality.dry.rawValue),
                O("sticky", HKCategoryValueCervicalMucusQuality.sticky.rawValue),
                O("creamy", HKCategoryValueCervicalMucusQuality.creamy.rawValue),
                O("watery", HKCategoryValueCervicalMucusQuality.watery.rawValue),
                O("egg-white", HKCategoryValueCervicalMucusQuality.eggWhite.rawValue),
            ], "Cervical mucus quality for fertility tracking."),
            "sexual-activity": category(.sexualActivity, "reproductive", false, occurrence, "Sexual activity occurrence."),
            "pregnancy": category(.pregnancy, "reproductive", false, occurrence, "User is currently pregnant."),
            "pregnancy-test": category(.pregnancyTestResult, "reproductive", false, testResult, "Pregnancy test result."),
            "contraceptive": category(.contraceptive, "reproductive", false, [
                O("unspecified", HKCategoryValueContraceptive.unspecified.rawValue),
                O("implant", HKCategoryValueContraceptive.implant.rawValue),
                O("injection", HKCategoryValueContraceptive.injection.rawValue),
                O("iud", HKCategoryValueContraceptive.intrauterineDevice.rawValue),
                O("intravaginal-ring", HKCategoryValueContraceptive.intravaginalRing.rawValue),
                O("oral", HKCategoryValueContraceptive.oral.rawValue),
                O("patch", HKCategoryValueContraceptive.patch.rawValue),
            ], "Contraceptive method used."),
            "lactation": category(.lactation, "reproductive", false, occurrence, "Lactation event (breastfeeding/pumping)."),
            "sleep": category(.sleepAnalysis, "sleep", true, [
                O("inBed", HKCategoryValueSleepAnalysis.inBed.rawValue),
                O("asleep", HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue),
                O("awake", HKCategoryValueSleepAnalysis.awake.rawValue),
                O("rem", HKCategoryValueSleepAnalysis.asleepREM.rawValue),
                O("core", HKCategoryValueSleepAnalysis.asleepCore.rawValue),
                O("deep", HKCategoryValueSleepAnalysis.asleepDeep.rawValue),
            ], "Sleep stage/state over a time range.", aliases: [
                // The names `sleep` prints, so its output can be logged back.
                "asleepunspecified": .value(HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue),
                "asleeprem": .value(HKCategoryValueSleepAnalysis.asleepREM.rawValue),
                "asleepcore": .value(HKCategoryValueSleepAnalysis.asleepCore.rawValue),
                "asleepdeep": .value(HKCategoryValueSleepAnalysis.asleepDeep.rawValue),
            ]),
            "mindful-session": category(.mindfulSession, "mindfulness", true, nil, "Mindfulness / meditation session."),
            "toothbrushing": category(.toothbrushingEvent, "hygiene", true, nil, "Toothbrushing event."),
            "handwashing": category(.handwashingEvent, "hygiene", true, nil, "Handwashing event."),
            "high-heart-rate-event": category(.highHeartRateEvent, "cardio-event", false, nil, "Apple Watch high-heart-rate notification event."),
            "low-heart-rate-event": category(.lowHeartRateEvent, "cardio-event", false, nil, "Apple Watch low-heart-rate notification event."),
            "irregular-heart-rhythm-event": category(.irregularHeartRhythmEvent, "cardio-event", false, nil, "Apple Watch irregular-rhythm notification."),
            "low-cardio-fitness-event": category(.lowCardioFitnessEvent, "cardio-event", false, nil, "Low cardio-fitness (VO2 max) notification."),
            "apple-stand-hour": category(.appleStandHour, "activity", false, [
                O("idle", HKCategoryValueAppleStandHour.idle.rawValue),
                O("stood", HKCategoryValueAppleStandHour.stood.rawValue),
            ], "Apple Stand Hour — whether the user stood during that hour."),
            "walking-steadiness-event": category(.appleWalkingSteadinessEvent, "mobility", false, [
                O("initial-low", HKCategoryValueAppleWalkingSteadinessEvent.initialLow.rawValue),
                O("initial-very-low", HKCategoryValueAppleWalkingSteadinessEvent.initialVeryLow.rawValue),
                O("repeat-low", HKCategoryValueAppleWalkingSteadinessEvent.repeatLow.rawValue),
                O("repeat-very-low", HKCategoryValueAppleWalkingSteadinessEvent.repeatVeryLow.rawValue),
            ], "Walking Steadiness notification event."),
            // By raw value: the Swift constant is deprecated (iOS 14) but the type still reads and writes.
            "audio-exposure-event": category(HKCategoryTypeIdentifier(rawValue: "HKCategoryTypeIdentifierAudioExposureEvent"), "audio", false, nil, "Loud audio exposure event (deprecated; use environmental/headphone variants)."),
            "environmental-audio-exposure-event": category(.environmentalAudioExposureEvent, "audio", false, nil, "Environmental loud-sound exposure event."),
            "headphone-audio-exposure-event": category(.headphoneAudioExposureEvent, "audio", false, nil, "Headphone loud-audio exposure event."),
            "bleeding-during-pregnancy": category(.bleedingDuringPregnancy, "reproductive", false, bleeding, "Bleeding observed during pregnancy — iOS 18+.", aliases: bleedingAliases),
            "bleeding-after-pregnancy": category(.bleedingAfterPregnancy, "reproductive", false, bleeding, "Postpartum bleeding — iOS 18+.", aliases: bleedingAliases),
            "sleep-apnea-event": category(.sleepApneaEvent, "sleep", true, nil, "Sleep apnea detection event — iOS 18+."),
            "hypertension-event": category(.hypertensionEvent, "cardio-event", false, nil, "Hypertension notification — iOS 26.2+."),
        ]
    }()

    /// The HealthKit value to store for a category --value: a listed name or
    /// alias (case-insensitive), or a number picking a listed name by index
    /// (so symptoms take 0-3 for not-present…severe). Types without names
    /// take the raw integer.
    static func categoryValue(_ kind: CategoryKind, _ text: String) -> Result<Int, CategoryValueError> {
        guard let options = kind.options else { return .success((text as NSString).integerValue) }
        let lower = text.lowercased()
        var stored = options.first(where: { $0.name.lowercased() == lower })?.stored ?? kind.aliases[lower]
        let index = (text as NSString).integerValue
        if stored == nil, !text.isEmpty, index > 0 || text == "0", options.indices.contains(index) {
            stored = options[index].stored
        }
        switch stored {
        case .value(let raw): return .success(raw)
        case .rejected(let reason): return .failure(CategoryValueError(message: "Invalid --value '\(text)': \(reason)"))
        case nil:
            let names = options.map(\.name).joined(separator: ", ")
            return .failure(CategoryValueError(message: "Invalid --value '\(text)'. Valid values: \(names)"))
        }
    }

    struct CategoryValueError: Error { let message: String }

    /// Metadata HealthKit requires on a category sample: menstrual flow must
    /// say whether the day starts a cycle (`--cycle-start`), or creating the
    /// sample raises.
    static func requiredCategoryMetadata(_ kind: CategoryKind, cycleStart: Bool) -> [String: Any]? {
        kind.id == .menstrualFlow ? [HKMetadataKeyMenstrualCycleStart: cycleStart] : nil
    }

    /// Closest known type name for a typo: an exact match ignoring hyphens, else
    /// the shortest name containing (or contained in) the input.
    static func closestTypeName(_ input: String) -> String? {
        let lower = input.lowercased()
        let bare = lower.replacingOccurrences(of: "-", with: "")
        var best: String?
        for candidate in quantityNames + categoryNames {
            // NSString's containsString: is false for an empty needle; Swift's contains is true.
            if (candidate as NSString).contains(lower) || (lower as NSString).contains(candidate) {
                if best == nil || candidate.utf16.count < best!.utf16.count { best = candidate }
            }
            if candidate.replacingOccurrences(of: "-", with: "") == bare { return candidate }
        }
        return best
    }

    // MARK: - types

    static func types(_ call: NativeToolCall) -> Int32 {
        let quantities = quantityNames.compactMap { name -> [String: Any]? in
            guard let kind = quantityKinds[name] else { return nil }
            return ["name": name, "unit": kind.label, "desc": kind.desc, "hk_identifier": kind.id.rawValue]
        }
        let categories = categoryNames.compactMap { name -> [String: Any]? in
            guard let kind = categoryKinds[name] else { return nil }
            var entry: [String: Any] = ["name": name, "group": kind.group, "desc": kind.desc,
                                        "duration_based": kind.durationBased, "hk_identifier": kind.id.rawValue]
            if let values = kind.values { entry["valid_values"] = values }
            return entry
        }
        return call.ok("types", [
            "quantity_types": quantities,
            "category_types": categories,
            "characteristic_types": [
                ["name": "biological-sex", "desc": "User's biological sex (male / female / other)."],
                ["name": "date-of-birth", "desc": "User's date of birth (ISO date)."],
                ["name": "blood-type", "desc": "Blood type (e.g. O+, A−)."],
                ["name": "fitzpatrick-skin-type", "desc": "Fitzpatrick skin type I–VI (sun reactivity)."],
                ["name": "wheelchair-use", "desc": "Whether the user uses a wheelchair."],
                ["name": "activity-move-mode", "desc": "Activity move mode (active energy vs. move minutes)."],
            ],
            "special_types": [
                ["name": "workouts", "desc": "HKWorkout — completed workout sessions with metadata."],
                ["name": "summary", "desc": "HKActivitySummary — daily activity ring totals & goals."],
                ["name": "ecg", "desc": "HKElectrocardiogram — Apple Watch ECG recordings (iOS 14+)."],
                ["name": "audiogram", "desc": "HKAudiogramSample — hearing test results (iOS 13+)."],
                ["name": "vision-rx", "desc": "HKVisionPrescription — glasses/contacts prescriptions (iOS 16+)."],
                ["name": "assessment", "desc": "HKScoredAssessment — GAD-7 / PHQ-9 mental health screeners (iOS 18+)."],
                ["name": "state-of-mind", "desc": "HKStateOfMind — mood/emotion log with valence & labels (iOS 18+)."],
            ],
            "usage": [
                "read_quantity": "apple-healthkit log <quantity-name> ... or use a dedicated read subcommand. List names: see quantity_types[*].name.",
                "write_quantity": "apple-healthkit log --type <quantity-name> --value <number>",
                "write_category": "apple-healthkit log --type <category-name> --value <enum-or-severity> [--date|--start/--end]",
                "hint": "Pick the type whose 'desc' best matches the user's request.",
            ],
        ])
    }
}
#endif
