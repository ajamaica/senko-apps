import Foundation

extension ProviderConfigDB {
    func loadThinkingRules(instanceId: String) -> [ThinkingRule] {
        (rows("SELECT id,scope_kind,scope_pattern,wire_format_json,echo_field,echo_timing,label FROM provider_thinking_rules WHERE instance_id=? AND is_builtin=0 ORDER BY sort_order ASC", [instanceId]) ?? []).compactMap { row in
            guard let text = row["wire_format_json"] as? String,
                  let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let wire = ThinkingWireFormat.fromPersistedJSON(object) else {
                AppLogger(category: "ProviderConfigDB").warning("Skipped unreadable thinking rule id=\(row["id"] as? String ?? "unknown")")
                return nil
            }
            return ThinkingRule(kind: .custom, scope: .fromPersisted(kind: row["scope_kind"] as? String ?? "", pattern: row["scope_pattern"] as? String),
                wireFormat: wire, reasoningEcho: .fromPersisted(field: row["echo_field"] as? String, timing: row["echo_timing"] as? String),
                label: row["label"] as? String ?? "", id: row["id"] as? String ?? "")
        }
    }
    @discardableResult func upsertThinkingRule(_ rule: ThinkingRule, instanceId: String, sortOrder: Int) -> Bool {
        let wire = rule.wireFormat ?? .omitEverything
        guard let data = try? JSONSerialization.data(withJSONObject: wire.persistedJSON), let json = String(data: data, encoding: .utf8) else { return false }
        let now = Date().timeIntervalSince1970
        return writeRule(id: rule.id, instanceId: instanceId, sortOrder: sortOrder, scopeKind: rule.scope.persistedKind,
            scopePattern: rule.scope.persistedPattern, wireFormatJson: json, echoField: rule.reasoningEcho?.fieldName,
            echoTiming: rule.reasoningEcho?.persistedTiming, label: rule.label, createdAt: now, updatedAt: now)
    }
    @discardableResult func upsertThinkingRuleFromInbound(id: String, instanceId: String, sortOrder: Int, scopeKind: String,
        scopePattern: String?, wireFormatJson: String, echoField: String?, echoTiming: String?, label: String,
        createdAt: Double, updatedAt: Double) -> Bool {
        let old = rows("SELECT updated_at FROM provider_thinking_rules WHERE id=?", [id])?.first?["updated_at"] as? Double
        if let old, old >= updatedAt { return false }
        return writeRule(id: id, instanceId: instanceId, sortOrder: sortOrder, scopeKind: scopeKind, scopePattern: scopePattern,
            wireFormatJson: wireFormatJson, echoField: echoField, echoTiming: echoTiming, label: label, createdAt: createdAt, updatedAt: updatedAt)
    }
    private func writeRule(id: String, instanceId: String, sortOrder: Int, scopeKind: String, scopePattern: String?,
        wireFormatJson: String, echoField: String?, echoTiming: String?, label: String, createdAt: Double, updatedAt: Double) -> Bool {
        let columns = ProviderDatabaseSchema.ruleColumns
        let updates = columns.split(separator: ",").filter { $0 != "id" && $0 != "created_at" }.map { "\($0)=excluded.\($0)" }.joined(separator: ",")
        return database.execute("INSERT INTO provider_thinking_rules(\(columns)) VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET \(updates)",
            [id, instanceId, sortValue(sortOrder), scopeKind, scopePattern, wireFormatJson, echoField, echoTiming, label, createdAt, updatedAt])
    }
    func thinkingRuleRow(id: String) -> [String: Any]? {
        rows("SELECT \(ProviderDatabaseSchema.ruleColumns) FROM provider_thinking_rules WHERE id=? AND is_builtin=0", [id])?.first
    }
    @discardableResult func deleteThinkingRule(id: String) -> Bool { database.execute("DELETE FROM provider_thinking_rules WHERE id=?", [id]) }
    func allCustomThinkingRuleIds() -> [String] {
        (database.query("SELECT id FROM provider_thinking_rules WHERE is_builtin=0") ?? []).compactMap { $0["id"] as? String }
    }
    @discardableResult func reorderThinkingRules(instanceId: String, orderedIds: [String]) -> Bool {
        guard database.execute("BEGIN IMMEDIATE") else { return false }
        for (index, id) in orderedIds.enumerated() {
            guard database.execute("UPDATE provider_thinking_rules SET sort_order=? WHERE id=? AND instance_id=?", [sortValue(index), id, instanceId]) else {
                database.execute("ROLLBACK")
                return false
            }
        }
        return database.execute("COMMIT")
    }
}
