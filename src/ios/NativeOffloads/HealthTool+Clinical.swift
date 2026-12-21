#if !targetEnvironment(macCatalyst)
import HealthKit

/// Profile and clinical reads: `characteristic`, `ecg`, `audiogram`,
/// `vision-rx`, `assessment` and `state-of-mind`.
extension HealthTool {

    // MARK: - characteristic

    // Characteristics are read-only profile fields, not samples. --type picks
    // one; without it every field is read.
    static func characteristic(_ call: NativeToolCall) -> Int32 {
        let filter = call.value("--type")?.lowercased()
        func want(_ name: String) -> Bool { filter == nil || filter == name }
        let fields: [(name: String, id: HKCharacteristicTypeIdentifier)] = [
            ("biological-sex", .biologicalSex), ("date-of-birth", .dateOfBirth), ("blood-type", .bloodType),
            ("fitzpatrick-skin-type", .fitzpatrickSkinType), ("wheelchair-use", .wheelchairUse),
            ("activity-move-mode", .activityMoveMode),
        ]
        let read = Set<HKObjectType>(fields.filter { want($0.name) }.map { HKCharacteristicType($0.id) })
        guard !read.isEmpty else {
            return call.usage("characteristic", "Unknown --type. Valid: biological-sex, date-of-birth, blood-type, fitzpatrick-skin-type, wheelchair-use, activity-move-mode")
        }
        if let exit = requireAccess(call, "characteristic", read: read) { return exit }

        let store = store
        var data: [String: Any] = [:]
        if want("biological-sex"), let sex = try? store.biologicalSex() {
            data["biological_sex"] = switch sex.biologicalSex {
            case .female: "female"
            case .male: "male"
            case .other: "other"
            default: "not-set"
            }
        }
        if want("date-of-birth"), let birth = try? (store as LegacyDateOfBirth).dateOfBirth() {
            data["date_of_birth"] = NativeTool.format(birth)
        }
        if want("blood-type"), let blood = try? store.bloodType() {
            data["blood_type"] = switch blood.bloodType {
            case .aPositive: "A+"
            case .aNegative: "A-"
            case .bPositive: "B+"
            case .bNegative: "B-"
            case .abPositive: "AB+"
            case .abNegative: "AB-"
            case .oPositive: "O+"
            case .oNegative: "O-"
            default: "not-set"
            }
        }
        if want("fitzpatrick-skin-type"), let skin = try? store.fitzpatrickSkinType() {
            data["fitzpatrick_skin_type"] = skin.skinType == .notSet ? "not-set" : "type-\(skin.skinType.rawValue)"
        }
        if want("wheelchair-use"), let wheelchair = try? store.wheelchairUse() {
            data["wheelchair_use"] = switch wheelchair.wheelchairUse {
            case .yes: "yes"
            case .no: "no"
            default: "not-set"
            }
        }
        if want("activity-move-mode"), let mode = try? store.activityMoveMode() {
            data["activity_move_mode"] = switch mode.activityMoveMode {
            case .activeEnergy: "active-energy"
            case .appleMoveTime: "move-time"
            default: "not-set"
            }
        }
        return call.ok("characteristic", data)
    }

    // MARK: - Sample reads

    /// Newest-first samples of `type`, capped by --limit (no truncation
    /// warning), plus the range they were read over.
    private static func readSamples(_ call: NativeToolCall, _ action: String, what: String,
                                    type: HKSampleType) throws(ReadExit) -> (samples: [HKSample], range: [String: Any]) {
        if let exit = requireAccess(call, action, read: [type]) { throw ReadExit(code: exit) }
        let (start, end) = dateRange(call)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        do {
            return (try querySamples(type, predicate, limit: limit(call), sort: newestFirst), range(start, end))
        } catch {
            throw ReadExit(code: failRead(call, action, what, error))
        }
    }

    /// The exit code of a read that already printed its error.
    private struct ReadExit: Error { let code: Int32 }

    static func ecg(_ call: NativeToolCall) -> Int32 {
        let read: (samples: [HKSample], range: [String: Any])
        do { read = try readSamples(call, "ecg", what: "ECG", type: HKObjectType.electrocardiogramType()) } catch { return error.code }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let items = read.samples.compactMap { $0 as? HKElectrocardiogram }.map { ecg -> [String: Any] in
            let classification = switch ecg.classification {
            case .sinusRhythm: "sinusRhythm"
            case .atrialFibrillation: "atrialFibrillation"
            case .inconclusiveLowHeartRate: "inconclusiveLowHeartRate"
            case .inconclusiveHighHeartRate: "inconclusiveHighHeartRate"
            case .inconclusivePoorReading: "inconclusivePoorReading"
            case .inconclusiveOther: "inconclusiveOther"
            case .unrecognized: "unrecognized"
            default: "notSet"
            }
            var item: [String: Any] = [
                "start": NativeTool.format(ecg.startDate),
                "end": NativeTool.format(ecg.endDate),
                "classification": classification,
                "num_voltage_measurements": ecg.numberOfVoltageMeasurements,
                "sampling_frequency_hz": ecg.samplingFrequency.map { $0.doubleValue(for: .hertz()) as Any } ?? NSNull(),
                "source": source(ecg),
            ]
            if let average = ecg.averageHeartRate { item["avg_bpm"] = average.doubleValue(for: bpm).rounded() }
            switch ecg.symptomsStatus {
            case .present: item["symptoms_present"] = true
            case HKElectrocardiogram.SymptomsStatus.none: item["symptoms_present"] = false
            default: break
            }
            return item
        }
        return call.ok("ecg", ["samples": items, "count": items.count, "range": read.range])
    }

    static func audiogram(_ call: NativeToolCall) -> Int32 {
        let read: (samples: [HKSample], range: [String: Any])
        do { read = try readSamples(call, "audiogram", what: "audiogram", type: HKObjectType.audiogramSampleType()) } catch { return error.code }
        let hertz = HKUnit.hertz(), dBHL = HKUnit.decibelHearingLevel()
        let items = read.samples.compactMap { $0 as? HKAudiogramSample }.map { audiogram -> [String: Any] in
            let points = audiogram.sensitivityPoints.map { point -> [String: Any] in
                let ears = point as LegacyEarSensitivity
                var entry: [String: Any] = ["frequency_hz": point.frequency.doubleValue(for: hertz)]
                if let left = ears.leftEarSensitivity { entry["left_ear_db_hl"] = left.doubleValue(for: dBHL) }
                if let right = ears.rightEarSensitivity { entry["right_ear_db_hl"] = right.doubleValue(for: dBHL) }
                return entry
            }
            return [
                "start": NativeTool.format(audiogram.startDate),
                "end": NativeTool.format(audiogram.endDate),
                "sensitivity_points": points,
                "source": source(audiogram),
            ]
        }
        return call.ok("audiogram", ["samples": items, "count": items.count, "range": read.range])
    }

    static func visionPrescriptions(_ call: NativeToolCall) -> Int32 {
        let read: (samples: [HKSample], range: [String: Any])
        do { read = try readSamples(call, "vision-rx", what: "vision prescription", type: HKObjectType.visionPrescriptionType()) } catch { return error.code }
        let items = read.samples.compactMap { $0 as? HKVisionPrescription }.map { prescription -> [String: Any] in
            let type = switch prescription.prescriptionType {
            case .glasses: "glasses"
            case .contacts: "contacts"
            default: "unknown"
            }
            return [
                "date_issued": NativeTool.format(prescription.dateIssued),
                "expiration_date": prescription.expirationDate.map { NativeTool.format($0) as Any } ?? NSNull(),
                "prescription_type": type,
                "source": source(prescription),
            ]
        }
        return call.ok("vision-rx", ["prescriptions": items, "count": items.count, "range": read.range])
    }

    // MARK: - assessment (GAD-7 / PHQ-9)

    static func assessment(_ call: NativeToolCall) -> Int32 {
        let which = call.value("--type")  // gad-7 | phq-9 | both
        let wantGAD = which == nil || which!.lowercased().hasPrefix("gad") || which == "both"
        let wantPHQ = which == nil || which!.lowercased().hasPrefix("phq") || which == "both"
        let gadType = HKScoredAssessmentType(.GAD7)
        let phqType = HKScoredAssessmentType(.PHQ9)

        var read = Set<HKObjectType>()
        if wantGAD { read.insert(gadType) }
        if wantPHQ { read.insert(phqType) }
        if let exit = requireAccess(call, "assessment", read: read) { return exit }

        let (start, end) = dateRange(call)
        let cap = limit(call)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        func entry(_ sample: HKSample, score: Int, risk: String, answers: [Int]) -> [String: Any] {
            ["start": NativeTool.format(sample.startDate), "end": NativeTool.format(sample.endDate),
             "score": score, "risk": risk, "answers": answers, "source": source(sample)]
        }

        var data: [String: Any] = [:]
        if wantGAD {
            let samples: [HKSample]
            do { samples = try querySamples(gadType, predicate, limit: cap, sort: newestFirst) } catch {
                return failRead(call, "assessment", "GAD-7 assessment", error)
            }
            data["gad7"] = samples.compactMap { $0 as? HKGAD7Assessment }.map { assessment in
                let risk = switch assessment.risk {
                case .noneToMinimal: "none-to-minimal"
                case .mild: "mild"
                case .moderate: "moderate"
                case .severe: "severe"
                default: "unknown"
                }
                return entry(assessment, score: assessment.score, risk: risk, answers: assessment.answers.map(\.rawValue))
            }
        }
        if wantPHQ {
            let samples: [HKSample]
            do { samples = try querySamples(phqType, predicate, limit: cap, sort: newestFirst) } catch {
                return failRead(call, "assessment", "PHQ-9 assessment", error)
            }
            data["phq9"] = samples.compactMap { $0 as? HKPHQ9Assessment }.map { assessment in
                let risk = switch assessment.risk {
                case .noneToMinimal: "none-to-minimal"
                case .mild: "mild"
                case .moderate: "moderate"
                case .moderatelySevere: "moderately-severe"
                case .severe: "severe"
                default: "unknown"
                }
                return entry(assessment, score: assessment.score, risk: risk, answers: assessment.answers.map(\.rawValue))
            }
        }
        data["range"] = range(start, end)
        return call.ok("assessment", data)
    }

    // MARK: - state-of-mind

    static func stateOfMind(_ call: NativeToolCall) -> Int32 {
        let read: (samples: [HKSample], range: [String: Any])
        do { read = try readSamples(call, "state-of-mind", what: "state of mind", type: HKObjectType.stateOfMindType()) } catch { return error.code }
        let items = read.samples.compactMap { $0 as? HKStateOfMind }.map { mood -> [String: Any] in
            let kind = switch mood.kind {
            case .momentaryEmotion: "momentary"
            case .dailyMood: "daily-mood"
            default: "unknown"
            }
            return [
                "start": NativeTool.format(mood.startDate),
                "end": NativeTool.format(mood.endDate),
                "kind": kind,
                "valence": mood.valence,
                "valence_classification": mood.valenceClassification.rawValue,
                "labels": mood.labels.map(\.rawValue),
                "associations": mood.associations.map(\.rawValue),
                "source": source(mood),
            ]
        }
        return call.ok("state-of-mind", [
            "samples": items,
            "count": items.count,
            "range": read.range,
            "valence_scale": "-1.0 very unpleasant ... 0 neutral ... +1.0 very pleasant",
        ])
    }
}

/// `dateOfBirth()` is deprecated in favour of date components, but the output
/// has always been the `Date` it returns. Called through a protocol to keep
/// that without a deprecation warning.
private protocol LegacyDateOfBirth {
    func dateOfBirth() throws -> Date
}

extension HKHealthStore: LegacyDateOfBirth {}

/// Per-ear sensitivities, deprecated in iOS 18 in favour of `tests`; kept for
/// the same output.
private protocol LegacyEarSensitivity {
    var leftEarSensitivity: HKQuantity? { get }
    var rightEarSensitivity: HKQuantity? { get }
}

extension HKAudiogramSensitivityPoint: LegacyEarSensitivity {}
#endif
