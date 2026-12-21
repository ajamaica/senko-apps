#if !targetEnvironment(macCatalyst)
import HealthKit

/// `batch --types t1,t2,...`: several metrics over one date range, with one
/// authorization prompt. Cumulative metrics are summed; the others return the
/// latest N samples. Problems that don't stop the run go in `data.warnings`
/// as `{code, message, types}` (GH#106), present only when non-empty.
extension HealthTool {

    /// Subcommand names and synonyms accepted as --types tokens.
    private static let batchAliases = [
        "hrv": "hrv-sdnn",
        "heart-rate-variability": "hrv-sdnn",
        "blood-oxygen": "oxygen-saturation",
        "spo2": "oxygen-saturation",
    ]

    /// Subcommands with no single backing sample type.
    private static let batchUnsupported: Set = [
        "cadence", "elevation", "workouts", "nutrition", "summary",
        "ecg", "audiogram", "vision-rx", "assessment", "state-of-mind", "characteristic",
    ]

    /// Activity-time types HealthKit aggregates as discrete but that read
    /// naturally as daily totals.
    private static let summedDiscreteTypes: Set<HKQuantityTypeIdentifier> = [
        .appleExerciseTime, .appleMoveTime, .appleStandTime, .timeInDaylight,
    ]

    /// HealthKit's own aggregation style decides, so every cumulative nutrient
    /// (minerals, vitamins, …) is summed rather than listed.
    private static func isCumulative(_ id: HKQuantityTypeIdentifier) -> Bool {
        HKQuantityType(id).aggregationStyle == .cumulative || summedDiscreteTypes.contains(id)
    }

    private static func warning(_ code: String, _ message: String, _ types: [String]) -> [String: Any] {
        ["code": code, "message": message, "types": types]
    }

    static func batch(_ call: NativeToolCall) -> Int32 {
        guard let typesArg = call.value("--types") ?? call.value("--type"), !typesArg.isEmpty else {
            return call.usage("batch", "Required: --types t1,t2,...  Pass a comma-separated list of metric names (see `apple-healthkit types` for valid names). The batch command requests authorization for all metrics in ONE prompt, then returns every metric's data over the same date range in one envelope.")
        }

        var quantityNames: [String] = [], categoryNames: [String] = []
        var unknownNames: [String] = [], unsupportedNames: [String] = []
        // Requested token → registry name. Results stay keyed by the requested
        // token so `results[what-I-asked-for]` always hits.
        var resolvedNames: [String: String] = [:], requestOrder: [String] = []
        var read = Set<HKObjectType>()
        for raw in typesArg.components(separatedBy: ",") {
            let name = raw.trimmingCharacters(in: .whitespaces).lowercased()
            if name.isEmpty { continue }
            if batchUnsupported.contains(name) { unsupportedNames.append(name); continue }
            let resolved = batchAliases[name] ?? name
            if resolvedNames.updateValue(resolved, forKey: name) == nil { requestOrder.append(name) }
            if let kind = quantityKind(resolved) {
                quantityNames.append(name)
                read.insert(HKQuantityType(kind.id))
            } else if let kind = categoryKind(resolved) {
                categoryNames.append(name)
                read.insert(HKCategoryType(kind.id))
            } else {
                unknownNames.append(name)
            }
        }

        if read.isEmpty {
            var error: [String: Any] = [
                "tool": name, "command": "batch",
                "error": "None of the --types names were recognized.",
                "unknown": unknownNames,
                "hint": "Run `apple-healthkit types` to see valid quantity/category names.",
            ]
            if !unsupportedNames.isEmpty {
                error["unsupported_in_batch"] = unsupportedNames
                error["hint"] = "Composite metrics (cadence, elevation, workouts, ...) have no single sample type — run their standalone subcommand instead. For everything else, run `apple-healthkit types` to see valid names."
            }
            call.emit(error)
            return NativeTool.Exit.invalidArgs
        }

        if let exit = requireAccess(call, "batch", read: read) { return exit }
        let (start, end) = dateRange(call)
        let perTypeLimit = limit(call, default: 20)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)

        var warnings: [[String: Any]] = []
        for unknown in unknownNames {
            let hint = closestTypeName(unknown).map { "Did you mean '\($0)'? " } ?? ""
            warnings.append(warning("unknown_type", "Unknown type '\(unknown)' — dropped. \(hint)Run `apple-healthkit types` for valid names.", [unknown]))
        }
        for unsupported in unsupportedNames {
            warnings.append(warning("unsupported_in_batch", "'\(unsupported)' is a composite metric with no single sample type — run `apple-healthkit \(unsupported)` directly instead.", [unsupported]))
        }
        for requested in requestOrder {
            let resolved = resolvedNames[requested]!
            if resolved != requested {
                warnings.append(warning("alias_resolved", "'\(requested)' accepted as '\(resolved)' (results are keyed by '\(requested)').", [requested]))
            }
        }

        /// Marks an entry as failed instead of publishing an empty or zero result (GH#128).
        func markFailed(_ entry: inout [String: Any], _ name: String, _ error: Error) {
            entry["error"] = readErrorCode(error)
            entry["error_message"] = readErrorMessage(error, name)
            warnings.append(warning("read_failed", readErrorMessage(error, name), [name]))
        }
        /// Truncation fields plus a `results_truncated` warning when --limit cut the list.
        func noteTruncation(_ entry: inout [String: Any], _ name: String, _ type: HKSampleType, returned: Int) {
            guard UInt(returned) >= perTypeLimit else { return }
            let total = countSamples(type, predicate)
            addTruncationWarning(&entry, returned: returned, total: total)
            if total > UInt(returned) {
                warnings.append(warning("results_truncated", "\(name): returned \(returned) of \(total) records (--limit \(perTypeLimit)).", [name]))
            }
        }

        var quantityResults: [String: Any] = [:]
        for name in quantityNames {
            let registryName = resolvedNames[name] ?? name
            let kind = quantityKind(registryName)!
            let type = HKQuantityType(kind.id)
            // Stored units back to the advertised ones (GH#66): percent as 0–100, water in mL.
            let scale = kind.scale == 0 ? 1 : kind.scale
            let cumulative = isCumulative(kind.id)
            var entry: [String: Any] = ["unit": kind.label, "desc": kind.desc, "cumulative": cumulative]
            if registryName != name { entry["resolved_as"] = registryName }

            if cumulative {
                do {
                    entry["sum"] = round4(try sum(type, unit: kind.unit, from: start, to: end) * scale)
                } catch {
                    markFailed(&entry, name, error)
                }
            } else {
                let samples: [HKSample]
                do { samples = try querySamples(type, predicate, limit: perTypeLimit, sort: newestFirst) } catch {
                    markFailed(&entry, name, error)
                    quantityResults[name] = entry
                    continue
                }
                // Values are also keyed by the metric's unit (ms, bpm, kg, …) so
                // parsers written for the single-metric commands read batch
                // output unchanged. Only short alphabetic labels qualify.
                let label = kind.label
                let metricKey: String? = (1...8).contains(label.utf16.count) && label != "count" && label != "value"
                    && label.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("A"..."Z").contains($0) }) ? label : nil
                let items = samples.compactMap { $0 as? HKQuantitySample }
                    // A unit mismatch would raise, so incompatible samples are skipped.
                    .filter { $0.quantity.is(compatibleWith: kind.unit) }
                    .map { sample -> [String: Any] in
                        let value = round4(sample.quantity.doubleValue(for: kind.unit) * scale)
                        var item: [String: Any] = ["date": NativeTool.format(sample.startDate), "value": value, "source": source(sample)]
                        if let metricKey { item[metricKey] = value }
                        return item
                    }
                entry["samples"] = items
                entry["count"] = items.count
                if let latest = items.first {
                    entry["latest_value"] = latest["value"]
                    entry["latest_date"] = latest["date"]
                }
                noteTruncation(&entry, name, type, returned: items.count)
            }
            quantityResults[name] = entry
        }

        var categoryResults: [String: Any] = [:]
        for name in categoryNames {
            let registryName = resolvedNames[name] ?? name
            let kind = categoryKind(registryName)!
            let type = HKCategoryType(kind.id)
            let samples: [HKSample]
            do { samples = try querySamples(type, predicate, limit: perTypeLimit, sort: newestFirst) } catch {
                var entry: [String: Any] = ["desc": kind.desc]
                markFailed(&entry, name, error)
                categoryResults[name] = entry
                continue
            }
            let items = samples.compactMap { $0 as? HKCategorySample }.map { sample -> [String: Any] in
                ["start": NativeTool.format(sample.startDate), "end": NativeTool.format(sample.endDate),
                 "value": sample.value, "source": source(sample)]
            }
            var entry: [String: Any] = ["desc": kind.desc, "samples": items, "count": items.count]
            if registryName != name { entry["resolved_as"] = registryName }
            noteTruncation(&entry, name, type, returned: items.count)
            categoryResults[name] = entry
        }

        var data: [String: Any] = [
            "range": range(start, end),
            "requested_count": quantityNames.count + categoryNames.count,
            "quantity": quantityResults,
            "category": categoryResults,
        ]
        // `unknown_types` stays for older callers; `warnings` is the structured form.
        if !unknownNames.isEmpty { data["unknown_types"] = unknownNames }
        if !warnings.isEmpty { data["warnings"] = warnings }
        return call.ok("batch", data)
    }
}
#endif
