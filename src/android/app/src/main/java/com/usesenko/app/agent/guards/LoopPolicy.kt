package com.usesenko.app.agent

import com.usesenko.app.logging.AppLogger

data class ToolCallRecord(val toolName: String, val argsHash: String, val resultHash: String? = null, val unknownToolName: String? = null, val toolCallId: String? = null, val timestamp: Long = System.currentTimeMillis())
enum class Level { NONE, WARNING, CRITICAL }
data class LoopCheckResult(val level: Level, val message: String? = null, val warningKey: String? = null) {
    companion object { val NONE = LoopCheckResult(Level.NONE) }
}
data class ToolLoopConfig(val historySize: Int = 30, val warningThreshold: Int = 10, val unknownToolThreshold: Int = 10, val criticalThreshold: Int = 20, val globalCircuitBreakerThreshold: Int = 30) {
    init {
        require(warningThreshold > 0) { "warningThreshold must be positive" }
        require(warningThreshold < criticalThreshold) { "warningThreshold ($warningThreshold) must be < criticalThreshold ($criticalThreshold)" }
        require(criticalThreshold < globalCircuitBreakerThreshold) { "criticalThreshold ($criticalThreshold) must be < globalCircuitBreakerThreshold ($globalCircuitBreakerThreshold)" }
        require(historySize >= globalCircuitBreakerThreshold) { "historySize ($historySize) must be >= globalCircuitBreakerThreshold ($globalCircuitBreakerThreshold)" }
    }
}
class ToolLoopDetector(private val config: ToolLoopConfig = ToolLoopConfig()) {
    private val history = mutableListOf<ToolCallRecord>()
    private val buckets = mutableMapOf<String, Int>()
    fun reset() { history.clear(); buckets.clear() }
    internal fun historySnapshot(): List<ToolCallRecord> = history.toList()
    private fun polling(tool: String, params: Map<String, Any?>): Boolean = tool == "command_status" || (tool == "process" && (params["action"] as? String)?.lowercase() in listOf("poll", "log"))
    private fun matching(tool: String, hash: String) = history.filter { it.toolName == tool && it.argsHash == hash }
    private fun streak(matches: List<ToolCallRecord>): Int {
        val last = matches.lastOrNull()?.resultHash ?: return 0
        return matches.asReversed().takeWhile { it.resultHash == last }.size
    }
    fun check(toolName: String, params: Map<String, Any?>): LoopCheckResult {
        val missing = history.asReversed().takeWhile { it.unknownToolName == toolName }.size
        if (missing >= config.unknownToolThreshold) return critical("unknown_tool_repeat", toolName, missing,
            "[LOOP BLOCKED] CRITICAL: attempted unavailable tool '$toolName' $missing times. Stop retrying that missing tool and answer without it.")
        val hash = ToolLoopFingerprint.arguments(toolName, params)
        val matches = matching(toolName, hash)
        val progress = streak(matches)
        if (progress >= config.globalCircuitBreakerThreshold) return critical("global_circuit_breaker", toolName, progress,
            "[LOOP BLOCKED] CRITICAL: $toolName has repeated identical no-progress outcomes $progress times. Session execution blocked by global circuit breaker.")
        if (polling(toolName, params) && progress >= config.criticalThreshold) return critical("known_poll_no_progress", toolName, progress,
            "[LOOP BLOCKED] CRITICAL: Called $toolName $progress times with identical no-progress results. Session execution blocked.")
        val count = if (polling(toolName, params)) progress else matches.size
        if (count < config.warningThreshold) return LoopCheckResult.NONE
        AppLogger.debug("ToolLoopDetector", if (polling(toolName, params)) "WARNING known_poll_no_progress tool=$toolName streak=$count" else "WARNING generic_repeat tool=$toolName count=$count")
        return warning(toolName, hash, count, polling(toolName, params))
    }
    fun record(toolName: String, params: Map<String, Any?>, result: String?, errorMessage: String? = null, toolCallId: String? = null): LoopCheckResult {
        val hash = ToolLoopFingerprint.arguments(toolName, params)
        history += ToolCallRecord(toolName, hash, ToolLoopFingerprint.outcome(result, errorMessage), ToolLoopFingerprint.unknownTool(errorMessage), toolCallId)
        while (history.size > config.historySize) history.removeAt(0)
        val matches = matching(toolName, hash)
        val poll = polling(toolName, params)
        val count = if (poll) streak(matches) else matches.size
        if (count < config.warningThreshold || (poll && count >= config.criticalThreshold)) return LoopCheckResult.NONE
        val resultWarning = warning(toolName, hash, count, poll)
        val key = resultWarning.warningKey!!
        val bucket = count / config.warningThreshold
        if (buckets[key] == bucket) return LoopCheckResult.NONE
        buckets[key] = bucket
        return resultWarning
    }
    private fun warning(tool: String, hash: String, count: Int, poll: Boolean): LoopCheckResult = if (poll) {
        LoopCheckResult(Level.WARNING, "[LOOP WARNING] You have called $tool $count times with no progress. Stop polling and either (1) increase wait time, or (2) report the task as failed.", "poll:$tool:$hash")
    } else {
        LoopCheckResult(Level.WARNING, "[LOOP WARNING] You have called $tool $count times with identical arguments. If this is not making progress, stop retrying and report the task as failed.", "repeat:$tool:$hash")
    }
    private fun critical(rule: String, tool: String, count: Int, message: String): LoopCheckResult {
        AppLogger.warning("ToolLoopDetector", "CRITICAL $rule tool=$tool streak=$count")
        return LoopCheckResult(Level.CRITICAL, message)
    }
}
