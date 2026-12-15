import Foundation
import SQLite3

enum ProviderDatabaseSchema {
    static let instanceColumns = "id,label,provider_type,credential_type,custom_base_url,append_v1_suffix,image_endpoint_mode,image_endpoint_resolved,custom_user_agent,azure_mode,is_enabled,sort_order,secret_blob,secret_kind,secret_updated_at,created_at,updated_at,extras_json"
    static let entryColumns = "id,provider_instance_id,base_model_json,overrides_json,is_custom,is_hidden,user_modified_at,sort_order,updated_at,extras_json"
    static let groupCoreColumns = "id,name,strategy,fallback_strategy,default_thinking_level,context_limit_tokens,context_limit_remembered,member_entry_ids_json,sort_order,updated_at,extras_json"
    static let groupColumns = groupCoreColumns + ",removed_members_json,added_members_json"
    static let ruleColumns = "id,instance_id,sort_order,scope_kind,scope_pattern,wire_format_json,echo_field,echo_timing,label,created_at,updated_at"
    static let rowTypes: [String: ProviderSQLite.Column] = [
        "credential_type": .optionalText, "custom_base_url": .optionalText, "append_v1_suffix": .boolean,
        "image_endpoint_mode": .optionalText, "image_endpoint_resolved": .optionalText, "custom_user_agent": .optionalText,
        "azure_mode": .boolean, "is_enabled": .boolean, "sort_order": .integer, "secret_blob": .optionalText,
        "secret_kind": .optionalText, "secret_updated_at": .optionalReal, "created_at": .real, "updated_at": .real,
        "extras_json": .optionalText, "overrides_json": .optionalText, "is_custom": .boolean, "is_hidden": .boolean,
        "user_modified_at": .optionalReal, "default_thinking_level": .optionalText, "context_limit_tokens": .optionalInteger,
        "context_limit_remembered": .optionalInteger, "removed_members_json": .map, "added_members_json": .map,
        "scope_pattern": .nullableText, "echo_field": .nullableText, "echo_timing": .nullableText
    ]
    static let createStatements = [
        """
        CREATE TABLE IF NOT EXISTS provider_instances (
            id TEXT PRIMARY KEY, label TEXT NOT NULL, provider_type TEXT NOT NULL, credential_type TEXT,
            custom_base_url TEXT, append_v1_suffix INTEGER NOT NULL DEFAULT 1, image_endpoint_mode TEXT,
            image_endpoint_resolved TEXT, custom_user_agent TEXT, azure_mode INTEGER NOT NULL DEFAULT 0,
            is_enabled INTEGER NOT NULL DEFAULT 1, sort_order INTEGER NOT NULL DEFAULT 0,
            secret_blob TEXT, secret_kind TEXT, secret_updated_at REAL, created_at REAL NOT NULL,
            updated_at REAL NOT NULL, extras_json TEXT)
        """,
        """
        CREATE TABLE IF NOT EXISTS provider_model_entries (
            id TEXT PRIMARY KEY, provider_instance_id TEXT NOT NULL REFERENCES provider_instances(id) ON DELETE CASCADE,
            base_model_json TEXT NOT NULL, overrides_json TEXT, is_custom INTEGER NOT NULL DEFAULT 0,
            is_hidden INTEGER NOT NULL DEFAULT 0, user_modified_at REAL, sort_order INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL, extras_json TEXT)
        """,
        "CREATE INDEX IF NOT EXISTS idx_entries_instance ON provider_model_entries(provider_instance_id)",
        """
        CREATE TABLE IF NOT EXISTS provider_model_groups (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, strategy TEXT NOT NULL, fallback_strategy TEXT NOT NULL,
            default_thinking_level TEXT, context_limit_tokens INTEGER, context_limit_remembered INTEGER,
            member_entry_ids_json TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0, updated_at REAL NOT NULL,
            extras_json TEXT, removed_members_json TEXT NOT NULL DEFAULT '{}', added_members_json TEXT NOT NULL DEFAULT '{}')
        """,
        "CREATE TABLE IF NOT EXISTS provider_local_kv (key TEXT PRIMARY KEY,value TEXT)",
        "CREATE TABLE IF NOT EXISTS provider_session_bindings (session_id TEXT PRIMARY KEY,binding_json TEXT NOT NULL,updated_at REAL NOT NULL)",
        "CREATE TABLE IF NOT EXISTS provider_session_inference_configs (session_id TEXT PRIMARY KEY,config_json TEXT NOT NULL,updated_at REAL NOT NULL)"
    ]
    static let agentLoopSQL = "CREATE TABLE IF NOT EXISTS provider_agent_loop_ids (kind TEXT NOT NULL,target_id TEXT NOT NULL,sort_order INTEGER NOT NULL,PRIMARY KEY(kind,target_id))"
    static let rulesSQL = """
        CREATE TABLE IF NOT EXISTS provider_thinking_rules (
            id TEXT PRIMARY KEY,instance_id TEXT NOT NULL,sort_order INTEGER NOT NULL,scope_kind TEXT NOT NULL,
            scope_pattern TEXT,wire_format_json TEXT NOT NULL,echo_field TEXT,echo_timing TEXT,
            label TEXT NOT NULL DEFAULT '',is_builtin INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL DEFAULT 0,updated_at REAL NOT NULL DEFAULT 0)
        """
    static let ruleIndexSQL = "CREATE INDEX IF NOT EXISTS idx_thinking_rules_instance ON provider_thinking_rules(instance_id,sort_order)"

    static func open(_ database: ProviderSQLite) {
        for pragma in ["journal_mode=WAL", "foreign_keys=ON", "synchronous=NORMAL"] { database.execute("PRAGMA " + pragma) }
        repair(database, table: "provider_instances", columns: [("custom_user_agent", "TEXT"), ("azure_mode", "INTEGER NOT NULL DEFAULT 0")])
        repairGroups(database)
        database.execute(agentLoopSQL); database.execute(rulesSQL); database.execute(ruleIndexSQL)
        let version = Int(database.query("PRAGMA user_version")?.first?["user_version"] as? String ?? "0") ?? 0
        if version < 1 {
            guard database.execute("BEGIN IMMEDIATE") else { return }
            for sql in createStatements { database.execute(sql) }
            repairGroups(database)
            database.execute("PRAGMA user_version=2")
            database.execute("COMMIT")
        } else if version < 2 { database.execute("PRAGMA user_version=2") }
    }
    static func repairGroups(_ database: ProviderSQLite) {
        repair(database, table: "provider_model_groups", columns: [("removed_members_json", "TEXT NOT NULL DEFAULT '{}'"), ("added_members_json", "TEXT NOT NULL DEFAULT '{}'")])
    }
    private static func repair(_ database: ProviderSQLite, table: String, columns: [(String, String)]) {
        let found = Set((database.query("PRAGMA table_info(\(table))") ?? []).compactMap { $0["name"] as? String })
        guard !found.isEmpty else { return }
        for (name, definition) in columns where !found.contains(name) { database.execute("ALTER TABLE \(table) ADD COLUMN \(name) \(definition)") }
    }
}
