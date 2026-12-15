import Foundation

/// The `senko-config` operations, on the main actor. Every result is a flat
/// "bridge envelope" (`ok`, `error`, `reason`, optional `user_message`, plus
/// operation-specific keys) that the CLI prints as is.
@MainActor
enum ConfigService {
    static let auditURL = "senko://settings/logs?tab=config-audit"
    private static let logger = AppLogger(category: "SenkoConfig")

    private static var registry: ConfigRegistry {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        return ConfigRegistry.shared
    }

    // MARK: - Envelopes

    nonisolated static func failure(_ code: String, _ reason: String, userMessage: String? = nil) -> [String: Any] {
        var out: [String: Any] = ["ok": false, "error": code, "reason": reason]
        if let userMessage { out["user_message"] = userMessage }
        return out
    }

    nonisolated static func disabledEnvelope() -> [String: Any] {
        ["ok": false, "error": "permission_denied",
         "reason": "senko-config is disabled in Settings › Permissions",
         "user_message": "senko-config is turned off in Senko. Turn on \"Allow senko-config\" in Settings › Permissions (senko://settings/permissions), or change this setting yourself in the app."]
    }

    private static let unavailableMessage = "This setting isn't available on this device."

    // MARK: - Discovery

    static func topics() -> [String] { registry.topics }

    static func fieldDescriptions(topic: String) -> [[String: Any]] {
        registry.fields(forTopic: topic).map { field in
            ["path": field.path, "display_name": field.displayName, "description": field.description,
             "schema": field.schema.helpText, "access": field.access.rawValue, "risk": field.risk.rawValue,
             "revertable": field.revertable]
        }
    }

    // MARK: - Read

    static func read(path: String, filter: String?, page: Int, pageSize: Int) -> [String: Any] {
        guard SenkoConfigPermissionStore.isEnabled() else { return disabledEnvelope() }
        guard let field = registry.resolve(path) else {
            return failure("unknown_path", "unknown path '\(path)'. Use list-topics and topic-help <topic> to find valid paths.")
        }
        if field.access == .hidden {
            return failure("permission_denied", "\(path) is hidden and cannot be read through senko-config")
        }
        if let reason = field.unavailableReason {
            return failure("feature_unavailable", reason, userMessage: unavailableMessage)
        }
        var value: ConfigValue
        do { value = try field.read() } catch {
            return failure("read_failed", "\(error)")
        }

        var out: [String: Any] = ["ok": true, "schema": field.schema.helpText, "display_name": field.displayName]
        let keywords = (filter ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if !keywords.isEmpty {
            let matches = { (v: ConfigValue) -> Bool in
                let text = v.jsonText.lowercased()
                return keywords.allSatisfy { text.contains($0) }
            }
            if case .array(let items) = value {
                let kept = items.filter(matches)
                out["total"] = items.count
                out["matched"] = kept.count
                value = .array(kept)
            } else {
                let hit = matches(value)
                out["total"] = 1
                out["matched"] = hit ? 1 : 0
                if !hit { value = .null }
            }
            out["filtered"] = true
            out["filter"] = filter
        }
        if case .array(let items) = value, page > 0 || pageSize > 0 {
            let size = min(max(pageSize > 0 ? pageSize : 20, 1), 100)
            let current = max(page, 1)
            let totalPages = max(1, (items.count + size - 1) / size)
            let start = (current - 1) * size
            value = .array(start < items.count ? Array(items[start..<min(start + size, items.count)]) : [])
            out["pagination"] = ["page": current, "page_size": size, "total": items.count,
                                 "total_pages": totalPages, "has_next": current < totalPages, "has_prev": current > 1]
            var hint = "Page \(current) of \(totalPages) (\(items.count) item\(items.count == 1 ? "" : "s"))."
            if current < totalPages {
                hint += " Next page: senko-config get \(path) --page \(current + 1) --page-size \(size)"
                if let filter, !keywords.isEmpty { hint += " --filter \"\(filter)\"" }
                hint += "."
            } else {
                hint += " This is the last page."
                if let filter, !keywords.isEmpty { hint += " Filter: \"\(filter)\"." }
            }
            out["agent_hint"] = hint
        }
        out["value"] = value.jsonText
        return out
    }

    // MARK: - Write

    private enum Operation {
        case field(ConfigField, ConfigValue)
        case add(ConfigCollection, ConfigValue)
        case remove(ConfigCollection, String)
    }

    private struct Planned {
        let operation: Operation
        let path: String
        let displayName: String
        let scope: String
        let verb: String
        let risk: ConfigRisk
        let oldJSON: String
        let newJSON: String
        let oldDisplay: String
        let newDisplay: String
    }

    private struct PlanFailure: Error { let envelope: [String: Any] }

    /// Validates every item, asks the user once, applies the approved rows in
    /// order and audits every attempt.
    static func write(items: [[String: Any]], caption: String?, actor: ConfigAuditActor, sessionId: String?,
                      skipConfirmation: Bool, revertOf: String? = nil) async -> [String: Any] {
        guard SenkoConfigPermissionStore.isEnabled() else { return disabledEnvelope() }
        var plan: [Planned] = []
        for item in items {
            do {
                plan.append(try await planItem(sessionId: sessionId, path: item["path"] as? String ?? "",
                                               valueJSON: item["value_json"] as? String ?? ""))
            } catch let planFailure as PlanFailure {
                return planFailure.envelope
            } catch {
                return failure("internal_error", "\(error)")
            }
        }

        let approvals: [Bool]
        if skipConfirmation {
            approvals = plan.map { _ in true }
        } else {
            let rows = plan.enumerated().map { index, p in
                PendingConfigItem(id: index, verb: p.verb, path: p.path, displayName: p.displayName,
                                  oldDisplay: ConfigRedaction.sheetText(p.oldDisplay),
                                  newDisplay: ConfigRedaction.sheetText(p.newDisplay), risk: p.risk)
            }
            switch await ConfigConfirmationGate.shared.request(caption: caption, items: rows) {
            case .timedOut:
                for p in plan { audit(p, actor: actor, sessionId: sessionId, status: .timeout, confirmed: false,
                                      caption: caption, revertOf: revertOf) }
                return failure("timeout", "the user did not answer the confirmation within \(Int(ConfigConfirmationGate.timeout)) s",
                               userMessage: "Nobody confirmed the change in Senko within \(Int(ConfigConfirmationGate.timeout)) seconds, so nothing changed. Open Senko and try again.")
            case .rejected:
                for p in plan { audit(p, actor: actor, sessionId: sessionId, status: .rejected, confirmed: true,
                                      caption: caption, revertOf: revertOf) }
                return failure("user_rejected", "the user cancelled the change",
                               userMessage: "The change was cancelled in Senko. Nothing was changed.")
            case .approved(let flags):
                approvals = flags
            }
        }
        guard approvals.count == plan.count else {
            return failure("internal_error", "the confirmation returned \(approvals.count) rows for \(plan.count) changes")
        }

        var applied: [[String: Any]] = []
        var auditIds: [String] = []
        var writeErrors: [[String: Any]] = []
        for (p, approved) in zip(plan, approvals) {
            guard approved else {
                audit(p, actor: actor, sessionId: sessionId, status: .rejected, confirmed: true, caption: caption, revertOf: revertOf)
                continue
            }
            do {
                var row: [String: Any] = ["display_name": p.displayName]
                var key = p.path
                switch p.operation {
                case let .field(field, value):
                    try field.write(value)
                    row["path"] = p.path
                    row["old"] = p.oldDisplay
                    row["new"] = p.newDisplay
                case let .add(collection, payload):
                    let newId = try collection.add(payload)
                    key = "\(collection.base).\(newId)"
                    row["path"] = key
                    row["old"] = ""
                    row["new"] = newId
                case let .remove(collection, childId):
                    try collection.remove(childId)
                    row["path"] = p.path
                    row["old"] = childId
                    row["new"] = ""
                }
                applied.append(row)
                auditIds.append(audit(p, key: key, actor: actor, sessionId: sessionId, status: .applied, confirmed: true,
                                      caption: caption, revertOf: revertOf))
            } catch {
                var entry: [String: Any] = ["path": p.path, "display_name": p.displayName, "reason": "\(error)"]
                if let code = (error as? ConfigError)?.writeErrorCode { entry["error"] = code }
                writeErrors.append(entry)
                logger.warning("[senko-config] write failed for \(p.path): \(error)")
            }
        }

        let reviewMessage = "Review or revert it in Senko under Settings › Logs › Config Changes (\(auditURL))."
        if writeErrors.isEmpty && applied.isEmpty {
            return failure("all_rejected", "the user switched off every change",
                           userMessage: "The change was rejected in Senko. Nothing was changed.")
        }
        if writeErrors.isEmpty {
            return ["ok": true, "applied": applied, "audit_ids": auditIds, "audit_url": auditURL,
                    "user_message": "Applied \(applied.count) change\(applied.count == 1 ? "" : "s"). " + reviewMessage]
        }
        let reasons = writeErrors.map { "\($0["path"] as? String ?? ""): \($0["reason"] as? String ?? "")" }.joined(separator: "; ")
        if applied.isEmpty {
            return ["ok": false, "error": "write_failed", "reason": reasons, "write_errors": writeErrors,
                    "user_message": "The change could not be applied: \(reasons)"]
        }
        return ["ok": false, "error": "partial_write_failed", "applied": applied, "audit_ids": auditIds,
                "write_errors": writeErrors, "reason": reasons,
                "user_message": "Applied \(applied.count) of \(applied.count + writeErrors.count) changes; the rest failed (\(reasons)). " + reviewMessage]
    }

    private static func planItem(sessionId: String?, path: String, valueJSON: String) async throws -> Planned {
        func fail(_ code: String, _ reason: String, _ message: String? = nil) -> PlanFailure {
            PlanFailure(envelope: failure(code, reason, userMessage: message))
        }
        func parsed() throws -> ConfigValue {
            do { return try ConfigValue.parse(valueJSON) } catch {
                throw fail("invalid_value", "\(path): value_json is not valid JSON: \(valueJSON.prefix(80))")
            }
        }

        // <base>.add / .append / .remove on a collection.
        for suffix in [".add", ".append", ".remove"] where path.hasSuffix(suffix) {
            let base = String(path.dropLast(suffix.count))
            guard let collection = registry.collections[base] else { continue }
            if suffix == ".remove" {
                if let denial = collection.removeDenial { throw fail("permission_denied", denial) }
                let value = try parsed()
                guard let childId = value.stringValue, !childId.isEmpty else {
                    throw fail("invalid_value", "\(path) expects the child id as a JSON string")
                }
                guard collection.contains(childId) else {
                    throw fail("not_found", "\(base) has no child '\(childId)'")
                }
                var snapshot: [String: ConfigValue] = [:]
                for field in collection.fields(for: childId) where field.access != .hidden {
                    if let v = try? field.read() { snapshot[field.path] = ConfigRedaction.collapseImage(v) }
                }
                return Planned(operation: .remove(collection, childId), path: "\(base).\(childId)",
                               displayName: collection.displayName, scope: base, verb: "remove", risk: collection.risk,
                               oldJSON: ConfigValue.object(snapshot).jsonText, newJSON: "",
                               oldDisplay: childId, newDisplay: "")
            }
            if let denial = collection.addDenial { throw fail("permission_denied", denial) }
            let payload = try parsed()
            do { _ = try ConfigSchema.json.validate(payload) } catch {
                throw fail("validation_failed", "\(path): \(error)")
            }
            let redacted = ConfigRedaction.redactPayload(payload)
            return Planned(operation: .add(collection, payload), path: "\(base).<new>",
                           displayName: collection.displayName, scope: base, verb: "add", risk: collection.risk,
                           oldJSON: "", newJSON: redacted.jsonText, oldDisplay: "", newDisplay: redacted.jsonText)
        }

        // Field write, possibly with an .append / .remove suffix for arrays.
        var fieldPath = path
        var suffix: String?
        for s in [".append", ".remove"] where path.hasSuffix(s) {
            let stripped = String(path.dropLast(s.count))
            if registry.resolve(stripped) != nil { fieldPath = stripped; suffix = s }
        }
        guard let field = registry.resolve(fieldPath) else {
            throw fail("unknown_path", "unknown path '\(path)'. Use list-topics and topic-help <topic> to find valid paths.")
        }
        if let reason = field.unavailableReason { throw fail("feature_unavailable", reason, unavailableMessage) }
        guard field.access == .readwrite else { throw fail("permission_denied", field.writeDeniedReason) }
        var value = try parsed()
        let old = (try? field.read()) ?? .null

        var verb = "set"
        switch suffix {
        case ".append"?:
            guard let element = field.schema.arrayElement else {
                throw fail("invalid_value", "\(fieldPath) is not an array; .append needs an array field")
            }
            do { value = try element.validate(value) } catch { throw fail("validation_failed", "\(error)") }
            value = .array((old.arrayValue ?? []) + [value])
            verb = "append"
        case ".remove"?:
            guard field.schema.arrayElement != nil else {
                throw fail("invalid_value", "\(fieldPath) is not an array; .remove needs an array field")
            }
            let items = old.arrayValue ?? []
            let kept = items.filter { $0 != value }
            guard kept.count < items.count else { throw fail("not_found", "\(value.displayText) is not in \(fieldPath)") }
            value = .array(kept)
            verb = "remove"
        default:
            do { value = try field.schema.validate(value) } catch { throw fail("validation_failed", "\(error)") }
        }

        if fieldPath == "soul.icon", let raw = value.stringValue, SoulIconSource.looksLikeImageSource(raw) {
            // The calling chat's files: a background chat never reads the foreground chat's.
            do { value = .string(try await SoulIconSource.resolveToDataURI(raw, sessionID: sessionId)) } catch {
                throw fail("validation_failed", "Can't use that image: \(error.localizedDescription)")
            }
        }

        var shownNew = ConfigRedaction.collapseImage(value)
        if ConfigRedaction.isSecretPath(fieldPath) { shownNew = ConfigRedaction.maskSecret(shownNew) }
        let shownOld = ConfigRedaction.collapseImage(old)
        return Planned(operation: .field(field, value), path: fieldPath, displayName: field.displayName,
                       scope: field.scope, verb: verb, risk: field.risk,
                       oldJSON: shownOld.jsonText, newJSON: shownNew.jsonText,
                       oldDisplay: shownOld.displayText, newDisplay: shownNew.displayText)
    }

    @discardableResult
    private static func audit(_ p: Planned, key: String? = nil, actor: ConfigAuditActor, sessionId: String?,
                              status: ConfigAuditStatus, confirmed: Bool, caption: String?, revertOf: String?) -> String {
        let entry = ConfigAuditEntry(actor: actor, sessionId: sessionId, scope: p.scope, key: key ?? p.path,
                                     oldValueJSON: p.oldJSON, newValueJSON: p.newJSON,
                                     confirmedAt: confirmed ? Date() : nil, status: status,
                                     revertOf: revertOf, caption: caption)
        ConfigAuditLog.shared.append(entry)
        return entry.id
    }

    // MARK: - Audit

    static func auditList(limit: Int, scope: String?) -> [String: Any] {
        guard SenkoConfigPermissionStore.isEnabled() else { return disabledEnvelope() }
        let entries = ConfigAuditLog.shared.recent(limit: limit, scope: scope)
        return ["ok": true, "count": entries.count, "capacity": ConfigAuditLog.capacity,
                "total_used": ConfigAuditLog.shared.usage().count, "entries": entries.map(\.cliDictionary)]
    }

    static func auditGet(id: String) -> [String: Any] {
        guard SenkoConfigPermissionStore.isEnabled() else { return disabledEnvelope() }
        guard let entry = ConfigAuditLog.shared.entry(id: id) else {
            return failure("not_found", "no audit entry with id '\(id)'")
        }
        return ["ok": true, "entry": entry.cliDictionary]
    }

    /// Re-applies an applied row's old value through the normal write path and,
    /// on success, marks the original row `reverted`.
    static func auditRevert(id: String, actor: ConfigAuditActor, sessionId: String?,
                            skipConfirmation: Bool) async -> [String: Any] {
        guard SenkoConfigPermissionStore.isEnabled() else { return disabledEnvelope() }
        guard let entry = ConfigAuditLog.shared.entry(id: id) else {
            return failure("not_found", "no audit entry with id '\(id)'")
        }
        guard entry.status == .applied else {
            return failure("not_revertable", "entry \(id) has status '\(entry.status.rawValue)'; only applied entries can be reverted")
        }
        guard let field = registry.resolve(entry.key), field.revertable else {
            return failure("not_revertable", "\(entry.key) cannot be reverted from the audit log")
        }
        let result = await write(items: [["path": field.path, "value_json": entry.oldValueJSON]],
                                 caption: "senko-config audit revert \(id.prefix(8))", actor: actor,
                                 sessionId: sessionId, skipConfirmation: skipConfirmation, revertOf: id)
        if result["ok"] as? Bool == true { ConfigAuditLog.shared.setStatus(id: id, .reverted) }
        return result
    }
}
