package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetLayout
import com.usesenko.app.office.sheets.core.SheetList
import com.usesenko.app.office.sheets.core.SheetViewport
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import org.json.JSONObject

/**
 * What [SheetsModel] needs from an open workbook: [EngineSession] (the Rust core) in the app, a fake
 * in the JVM tests. Errors are [SheetsEngine.BridgeException]s with the engine's code.
 */
interface SheetsSession {
    /** What the open kept, will drop or will change (warnings.md); U-3 reads `effect` and `summary`. */
    val openWarnings: List<SheetWarning>

    /** One GridCraft command at [revision]; a changed workbook answers with a new revision. */
    suspend fun run(json: String, revision: Long): SheetsEngine.Output
    suspend fun viewport(request: SheetViewport.Request): SheetViewport
    suspend fun layout(sheet: Int): SheetLayout
    suspend fun sheets(): SheetList

    /** `SS_COMMANDS`' raw JSON array: every command id and whether it is enabled now. */
    suspend fun commands(): String

    /** The workbook's current revision. */
    suspend fun revision(): Long
    suspend fun setLocale(json: String)
    suspend fun save(format: String): SheetsEngine.Saved

    /**
     * `SS_AGENT` (R4, src/shared/sheets/agent.md): the agent's outline, capped Markdown read, edit-batch check and change
     * summary, by `op`. No revision check. The reply's JSON text.
     */
    suspend fun agent(request: String): String =
        throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "This workbook can't answer the agent.")

    /** `SS_PREPARE_EDIT`: applies a batch (a JSON array of `{id, params}`) at [revision]; the `.xlsx` bytes to persist. */
    suspend fun prepareEdit(json: String, revision: Long): ByteArray =
        throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "This workbook can't prepare an edit.")

    /** `SS_COMMIT_EDIT` at the prepared [revision]: keeps the batch as one "Senko Edit" step; `{"revision", "results"}`. */
    suspend fun commitEdit(revision: Long): JSONObject =
        throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "There is no edit to keep.")

    /** `SS_EDIT`: a batch at [revision], all or nothing, one "Senko Edit" step; `{"results", "revision"}` (headless agent edits). */
    suspend fun edit(json: String, revision: Long): JSONObject =
        throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "This workbook can't run a batch.")

    /** `SS_CANCEL_EDIT`: drops a prepared batch; the workbook is as it was. */
    suspend fun cancelEdit() {}

    /** `SS_CHART_RENDER` (R5 wave 2): one chart's display list as JSON (senko_sheets.h). */
    suspend fun chartRender(request: String): String =
        throw SheetsEngine.BridgeException(SheetsEngine.INVALID, "invalid", "This workbook can't draw charts.")

    fun close()
}

/** [SheetsSession] over the Rust core. */
class EngineSession(private val engine: SheetsEngine) : SheetsSession {
    override val openWarnings: List<SheetWarning> get() = engine.openSheetWarnings
    override suspend fun run(json: String, revision: Long) = engine.run(json, revision)
    override suspend fun viewport(request: SheetViewport.Request) = engine.viewport(request)
    override suspend fun layout(sheet: Int) = engine.layout(sheet)
    override suspend fun sheets() = engine.sheets()
    override suspend fun commands(): String = engine.commands().text()
    override suspend fun revision(): Long = engine.inspect().json().getLong("revision")
    override suspend fun setLocale(json: String) = engine.setLocale(json)
    override suspend fun save(format: String) = engine.save(format)
    override suspend fun agent(request: String): String = engine.agent(request).text()
    override suspend fun prepareEdit(json: String, revision: Long): ByteArray = engine.prepareEdit(json, revision).bytes
    override suspend fun commitEdit(revision: Long): JSONObject = engine.commitEdit(revision).let { out ->
        runCatching { out.json() }.getOrNull()?.takeIf { it.has("revision") } ?: JSONObject().put("revision", out.revision)
    }
    override suspend fun edit(json: String, revision: Long): JSONObject = engine.edit(json, revision).let { out ->
        runCatching { out.json() }.getOrNull()?.takeIf { it.has("revision") } ?: JSONObject().put("revision", out.revision)
    }
    override suspend fun cancelEdit() = engine.cancelEdit()
    override suspend fun chartRender(request: String): String = engine.chartRender(request).text()
    override fun close() = engine.close()

    companion object {
        suspend fun open(name: String, bytes: ByteArray): SheetsSession = EngineSession(SheetsEngine.open(name, bytes))

        /** A blank workbook (`SS_CREATE`), for `senko-sheets create`. */
        suspend fun create(): SheetsSession = EngineSession(SheetsEngine.create())
    }
}

