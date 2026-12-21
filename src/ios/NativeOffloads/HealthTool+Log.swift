#if !targetEnvironment(macCatalyst)
import HealthKit

/// Writes: `log`, `log-blood-pressure` and `delete`.
extension HealthTool {

    // MARK: - Saving

    /// Saves `object`. When the save fails with an authorization error, rebuilds
    /// the store (it may cache a stale "denied"), asks again for `type` and
    /// retries once, which is what users expect after enabling the permission
    /// in Settings. The error is nil when a save timed out.
    static func save(_ object: HKObject, retryAuthorizing type: HKSampleType) -> (saved: Bool, error: Error?) {
        let first = saveOnce(object)
        guard !first.saved, isAuthError(first.error) else { return first }
        logger.info("[auth] save failed with auth error — rebuilding HKHealthStore and retrying")
        resetStore()
        if let message = authorize(read: [type], share: [type]) {
            return (false, NSError(domain: HKErrorDomain, code: HKError.Code.errorAuthorizationDenied.rawValue,
                                   userInfo: [NSLocalizedDescriptionKey: message]))
        }
        return saveOnce(object)
    }

    private static func saveOnce(_ object: HKObject) -> (saved: Bool, error: Error?) {
        let result = HealthSlot<(saved: Bool, error: Error?)>((false, nil))
        let done = DispatchSemaphore(value: 0)
        store.save(object) { success, error in
            result.value = (success, error)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)
        return result.value
    }

    private static func deleteOnce(_ objects: [HKObject]) -> (deleted: Bool, error: Error?) {
        let result = HealthSlot<(deleted: Bool, error: Error?)>((false, nil))
        let done = DispatchSemaphore(value: 0)
        store.delete(objects) { success, error in
            result.value = (success, error)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 30)
        return result.value
    }

    /// Error envelope for a failed write; a denial says where to enable `access`.
    private static func failWrite(_ call: NativeToolCall, _ action: String, _ error: Error?,
                                  fallback: String, access: String) -> Int32 {
        let denied = isAuthError(error)
        var message = error?.localizedDescription ?? fallback
        if denied {
            message += ". Open Settings > Health > Data Access & Devices > Senko and enable write access for '\(access)', then retry."
        }
        return call.fail(action, denied ? .authorizationDenied : .internalError, message,
                         exit: denied ? NativeTool.Exit.authDenied : NativeTool.Exit.error)
    }

    /// `--date`, or now when it is missing or unparseable.
    private static func sampleDate(_ call: NativeToolCall) -> Date {
        call.value("--date").flatMap(NativeTool.parseDate) ?? Date()
    }

    // MARK: - log-blood-pressure

    // The Health app's Blood Pressure card only shows correlations, so systolic
    // and diastolic are saved together as one HKCorrelation.
    static func logBloodPressure(_ call: NativeToolCall) -> Int32 {
        let action = "log-blood-pressure"
        guard let systolicText = call.value("--systolic"), let diastolicText = call.value("--diastolic") else {
            return call.usage(action, "Required: --systolic <mmHg> --diastolic <mmHg>. Optional: --date <iso8601>. Example: apple-healthkit log-blood-pressure --systolic 120 --diastolic 80")
        }
        let systolic = (systolicText as NSString).doubleValue
        let diastolic = (diastolicText as NSString).doubleValue
        guard systolic > 0, diastolic > 0 else {
            return call.usage(action, "--systolic and --diastolic must be positive numbers (mmHg).")
        }

        let systolicType = HKQuantityType(.bloodPressureSystolic)
        let diastolicType = HKQuantityType(.bloodPressureDiastolic)
        let correlationType = HKCorrelationType(.bloodPressure)
        // HealthKit refuses to authorize a correlation type; access to its
        // constituent quantity types is what lets the correlation save.
        let types: Set<HKSampleType> = [systolicType, diastolicType]
        if let exit = requireAccess(call, action, read: types, share: types) { return exit }

        let date = sampleDate(call)
        let mmHg = HKUnit.millimeterOfMercury()
        var correlation: HKCorrelation?
        if let exception = catchObjCException({
            let systolicSample = HKQuantitySample(type: systolicType, quantity: HKQuantity(unit: mmHg, doubleValue: systolic),
                                                  start: date, end: date)
            let diastolicSample = HKQuantitySample(type: diastolicType, quantity: HKQuantity(unit: mmHg, doubleValue: diastolic),
                                                   start: date, end: date)
            correlation = HKCorrelation(type: correlationType, start: date, end: date, objects: [systolicSample, diastolicSample])
        }) {
            return call.usage(action, "Invalid blood-pressure sample: \(exception.reason ?? exception.name)")
        }
        guard let correlation else { return NativeTool.Exit.error }

        // HealthKit saves the contained samples with the correlation. The retry
        // only needs to re-request one constituent type.
        let saved = save(correlation, retryAuthorizing: systolicType)
        if !saved.saved {
            return failWrite(call, action, saved.error, fallback: "Failed to save blood-pressure correlation", access: "Blood Pressure")
        }
        return call.ok(action, [
            "systolic": systolic,
            "diastolic": diastolic,
            "unit": "mmHg",
            "date": NativeTool.format(date),
            "correlation_uuid": correlation.uuid.uuidString,
            "saved": true,
        ])
    }

    // MARK: - log

    static func log(_ call: NativeToolCall) -> Int32 {
        let typeName = call.value("--type")
        let valueText = call.value("--value")

        // A lone systolic/diastolic sample saves fine but never shows in the
        // Health app; send callers to log-blood-pressure instead.
        if let typeName, ["blood-pressure-systolic", "blood-pressure-diastolic", "blood-pressure"].contains(typeName.lowercased()) {
            return call.usage("log", "Blood pressure must be written as a correlation (systolic + diastolic together) or the Health app will not display the entry. Use: apple-healthkit log-blood-pressure --systolic <mmHg> --diastolic <mmHg> [--date <iso>]")
        }
        guard let typeName, let valueText else {
            return call.usage("log", "Required: --type <name> --value <number|string>. Run 'apple-healthkit log --help' for all supported types.")
        }
        if let kind = quantityKind(typeName) { return logQuantity(call, typeName, valueText, kind) }
        if let kind = categoryKind(typeName) { return logCategory(call, typeName, valueText, kind) }

        let suggestion = closestTypeName(typeName)
        call.emit([
            "tool": name,
            "command": "log",
            "error": suggestion.map { "Unknown --type '\(typeName)'. Did you mean '\($0)'?" } ?? "Unknown --type '\(typeName)'.",
            "available_quantity_types": quantityNames,
            "available_category_types": categoryNames,
            "hint": "Use: apple-healthkit log --type <name> --value <number|string>",
        ])
        return NativeTool.Exit.invalidArgs
    }

    private static func logQuantity(_ call: NativeToolCall, _ typeName: String, _ valueText: String, _ kind: QuantityKind) -> Int32 {
        let input = (valueText as NSString).doubleValue
        let value = kind.scale != 1 && kind.scale != 0 ? input / kind.scale : input
        let type = HKQuantityType(kind.id)
        if let exit = requireAccess(call, "log", read: [type], share: [type]) { return exit }

        let date = sampleDate(call)
        var sample: HKQuantitySample?
        if let exception = catchObjCException({
            sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: kind.unit, doubleValue: value), start: date, end: date)
        }) {
            return call.usage("log", "Invalid quantity sample: \(exception.reason ?? exception.name)")
        }
        guard let sample else { return NativeTool.Exit.error }

        let saved = save(sample, retryAuthorizing: type)
        if !saved.saved { return failWrite(call, "log", saved.error, fallback: "Failed to save sample", access: typeName) }
        return call.ok("log", [
            "type": typeName,
            "value": round4(input),
            "unit": kind.label,
            "date": NativeTool.format(date),
            "saved": true,
        ])
    }

    private static func logCategory(_ call: NativeToolCall, _ typeName: String, _ valueText: String, _ kind: CategoryKind) -> Int32 {
        let value: Int
        switch categoryValue(kind, valueText) {
        case .success(let resolved): value = resolved
        case .failure(let error): return call.usage("log", error.message)
        }
        let type = HKCategoryType(kind.id)
        if let exit = requireAccess(call, "log", read: [type], share: [type]) { return exit }

        let start: Date, end: Date
        if kind.durationBased {
            start = call.value("--start").flatMap(NativeTool.parseDate) ?? Date(timeIntervalSinceNow: -3600)
            end = call.value("--end").flatMap(NativeTool.parseDate) ?? Date()
        } else {
            start = sampleDate(call)
            end = start
        }

        var sample: HKCategorySample?
        if let exception = catchObjCException({
            sample = HKCategorySample(type: type, value: value, start: start, end: end,
                                      metadata: requiredCategoryMetadata(kind, cycleStart: call.has("--cycle-start")))
        }) {
            return call.usage("log", "Invalid category sample: \(exception.reason ?? exception.name)")
        }
        guard let sample else { return NativeTool.Exit.error }

        let saved = save(sample, retryAuthorizing: type)
        if !saved.saved { return failWrite(call, "log", saved.error, fallback: "Failed to save category sample", access: typeName) }
        var data: [String: Any] = ["type": typeName, "value": valueText, "category_value": value, "saved": true]
        if kind.durationBased {
            data["start"] = NativeTool.format(start)
            data["end"] = NativeTool.format(end)
        } else {
            data["date"] = NativeTool.format(start)
        }
        return call.ok("log", data)
    }

    // MARK: - delete

    // HealthKit only lets an app delete its own samples, and one foreign sample
    // fails the whole batch, so the lookup is limited to this app's source.
    static func delete(_ call: NativeToolCall) -> Int32 {
        guard let typeName = call.value("--type") else {
            return call.usage("delete", "Required: --type <name>. Also provide --id <uuid> OR a date range (--today / --days N / --start --end).")
        }
        let sampleType: HKSampleType
        if let kind = quantityKind(typeName) {
            sampleType = HKQuantityType(kind.id)
        } else if let kind = categoryKind(typeName) {
            sampleType = HKCategoryType(kind.id)
        } else {
            let message = closestTypeName(typeName).map { "Unknown --type '\(typeName)'. Did you mean '\($0)'?" }
                ?? "Unknown --type '\(typeName)'."
            return call.usage("delete", message)
        }
        // Deleting needs write access, same as log.
        if let exit = requireAccess(call, "delete", read: [sampleType], share: [sampleType]) { return exit }

        let predicate: NSPredicate
        let rangeDescription: String
        if let id = call.value("--id") {
            guard let uuid = UUID(uuidString: id) else {
                return call.usage("delete", "Invalid --id '\(id)' (expected UUID)")
            }
            predicate = HKQuery.predicateForObjects(with: [uuid])
            rangeDescription = "id=\(id)"
        } else {
            let (start, end) = dateRange(call)
            predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            rangeDescription = "\(format(start)) → \(format(end))"
        }
        let ownSamples = NSCompoundPredicate(andPredicateWithSubpredicates: [
            predicate, HKQuery.predicateForObjects(from: HKSource.default()),
        ])

        // Look the samples up first to report their ids and tell "nothing
        // matched" from "delete failed".
        let matches: [HKSample]
        do { matches = try querySamples(sampleType, ownSamples, limit: UInt(HKObjectQueryNoLimit), sort: nil) } catch {
            return failRead(call, "delete", "pre-delete lookup", error)
        }
        if matches.isEmpty {
            return call.ok("delete", [
                "type": typeName,
                "range": rangeDescription,
                "deleted_count": 0,
                "deleted_ids": [String](),
                "note": "No matching samples written by this app in the given range.",
            ])
        }

        var result = deleteOnce(matches)
        if !result.deleted, isAuthError(result.error) {
            logger.info("[auth] delete failed with auth error — rebuilding HKHealthStore and retrying")
            resetStore()
            if authorize(read: [sampleType], share: [sampleType]) == nil { result = deleteOnce(matches) }
        }
        if !result.deleted {
            return failWrite(call, "delete", result.error, fallback: "Failed to delete samples", access: typeName)
        }
        return call.ok("delete", [
            "type": typeName,
            "range": rangeDescription,
            "deleted_count": matches.count,
            "deleted_ids": matches.map(\.uuid.uuidString),
        ])
    }
}
#endif
