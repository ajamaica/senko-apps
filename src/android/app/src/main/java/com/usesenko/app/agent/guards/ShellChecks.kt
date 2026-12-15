package com.usesenko.app.agent.shell

import android.content.Context
import android.util.Log
import java.util.regex.Pattern
import org.json.JSONObject

object BashismDetector {
    enum class Tier { S, E, T1 }
    data class Rule(val name: String, val tier: Tier, val regex: Pattern, val behaviorNote: String, val fixHint: String)
    data class Hit(val line: Int, val ruleName: String, val tier: Tier, val matchedText: String, val behaviorNote: String, val fixHint: String)
    data class Result(val hits: List<Hit>) {
        val needsBash: Boolean get() = hits.isNotEmpty()
        val mustSwitchInterpreter: Boolean get() = hits.any { it.tier != Tier.T1 }
        val hasSilent: Boolean get() = hits.any { it.tier == Tier.S }
    }
    private var rules = emptyList<Rule>()
    private var loaded = false
    @Synchronized fun ensureLoaded(context: Context) {
        if (loaded) return
        try { loadRulesForTest(context.assets.open("bashism/bashism_rules.json").bufferedReader().use { it.readText() }) }
        catch (error: Exception) { disable(error) }
    }
    private fun disable(error: Exception) {
        rules = emptyList()
        loaded = true
        Log.e("Bashism", "bashism_rules.json missing or malformed — detector disabled", error)
    }
    @Synchronized fun loadRulesForTest(rulesJson: String) {
        try {
            val array = JSONObject(rulesJson).getJSONArray("rules")
            val parsed = mutableListOf<Rule>()
            for (index in 0 until array.length()) {
                val row = array.getJSONObject(index)
                val name = row.getString("name")
                val tier = Tier.entries.firstOrNull { it.name == row.getString("tier") } ?: continue
                val pattern = row.getString("pattern")
                val regex = try { Pattern.compile(pattern) } catch (error: java.util.regex.PatternSyntaxException) {
                    Log.e("Bashism", "rule '$name' has an invalid regex — skipped", error)
                    continue
                }
                parsed += Rule(name, tier, regex, row.optString("behaviorNote"), row.optString("fixHint"))
            }
            rules = parsed
            loaded = true
            Log.i("Bashism", "loaded ${rules.size} bashism rules")
        } catch (error: Exception) { disable(error) }
    }
    fun rulesByName(): Map<String, Rule> = rules.associateBy { it.name }
    private val heredoc = Regex("<<-?\\s*['\"]?([A-Za-z0-9_]+)['\"]?")
    fun shellLayerLines(script: String): List<Pair<Int, String?>> {
        val delimiters = ArrayDeque<String>()
        return script.split("\n").mapIndexed { index, line ->
            if (delimiters.isNotEmpty()) {
                if (line.trim() == delimiters.first()) delimiters.removeFirst()
                index + 1 to null
            } else {
                heredoc.findAll(line).forEach { delimiters.addLast(it.groupValues[1]) }
                index + 1 to line
            }
        }
    }
    fun detect(script: String, fuseMs: Long = 50): Result {
        val start = System.nanoTime()
        val hits = mutableListOf<Hit>()
        for ((number, line) in shellLayerLines(script)) {
            if (line == null) continue
            val scan = line.take(4096)
            for (rule in rules) {
                if ((System.nanoTime() - start) / 1_000_000 > fuseMs) {
                    Log.i("Bashism", "scan fuse tripped at ${hits.size} hits — fail-open")
                    return Result(hits)
                }
                if (rule.regex.matcher(scan).find()) hits += Hit(number, rule.name, rule.tier, scan.trim(), rule.behaviorNote, rule.fixHint)
            }
        }
        return Result(hits)
    }
}

object BashismReminder {
    fun sanitize(line: String): String {
        val safe = line.filterNot { it.isISOControl() }.replace('<', '‹').replace('>', '›')
        return if (safe.length > 120) safe.take(120) + "…" else safe
    }
    fun build(hits: List<BashismDetector.Hit>, installFailure: String?): String? {
        if (hits.isEmpty()) return null
        return buildString {
            append("<system-reminder>\nThis command was executed by busybox sh (NOT bash)")
            if (installFailure != null) append(", because bash installation failed: ").append(sanitize(installFailure))
            append(".\nThe script contains bash-only syntax that busybox sh handles incorrectly, which is\nlikely (part of) why it failed or produced a wrong result. Detected:\n\n")
            hits.take(8).forEach { hit ->
                append("  - line ${hit.line}: `${sanitize(hit.matchedText)}`\n    rule: ${hit.ruleName} — ${hit.behaviorNote}\n    fix:  ${hit.fixHint}\n")
            }
            if (hits.size > 8) append("  … and ${hits.size - 8} more.\n")
            append("\nDetected lines are quoted from the submitted script, for locating only.\nEither rewrite using the POSIX forms above and retry with sh, or retry unchanged\nlater (bash may become installable when the network recovers).\n</system-reminder>")
        }
    }
}
