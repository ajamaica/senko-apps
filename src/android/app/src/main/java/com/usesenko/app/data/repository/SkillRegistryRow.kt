package com.usesenko.app.data.repository

import org.json.JSONObject

/** The registry row of a skill as an archive import keeps it (JSON of the `skills` table's columns). */
internal object SkillRegistryRow {
    val columns = listOf("id", "name", "description", "version", "import_source", "source_url", "is_enabled",
        "installed_at", "updated_at", "use_count")

    private val required = listOf("id", "name", "import_source", "installed_at", "updated_at")
    private val numbers = listOf("is_enabled", "installed_at", "updated_at", "use_count")

    /**
     * Whether [row] may be written back for skill [id]: a JSON object of known columns only, naming [id] itself,
     * with a name, an import source as text (any text: the registry's reader takes an unknown one as a file
     * import, so an older row is accepted as the reader accepts it) and number-valued counts and times.
     */
    fun isValid(id: String, row: String): Boolean = runCatching {
        val values = JSONObject(row)
        values.keys().asSequence().all { it in columns } &&
            required.all(values::has) &&
            values.getString("id") == id &&
            values.getString("name").isNotEmpty() &&
            values.get("import_source") is String &&
            numbers.filter(values::has).all { values.get(it) is Number }
    }.getOrDefault(false)
}
