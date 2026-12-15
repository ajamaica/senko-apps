package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.wait.Wait
import com.usesenko.app.wait.WaitCommand
import com.usesenko.app.wait.WaitPlanner
import com.usesenko.app.wait.WaitScheduler
import com.usesenko.app.wait.WaitStore
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** `senko-wait` — pause this chat and resume it later. */
class WaitOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val raw = request.argv.drop(1)
        if (raw.isEmpty() || raw.any { it == "-h" || it == "--help" }) return NativeOffloadResult(0, HELP)
        val args = OffloadArgs(raw)
        val parsed = when (val p = WaitCommand.parse(raw)) {
            is WaitCommand.Parse.Ok -> p.request
            is WaitCommand.Parse.Invalid -> return NativeOffloadResult(2, p.message + "\n" + if (p.showHelp) HELP else "")
        }
        val sessionId = request.sessionId
            ?: return NativeOffloadResult(2, "senko-wait: run this from a chat (no chat session found)\n")
        val now = System.currentTimeMillis() / 1000
        val body: JSONObject = when (parsed) {
            is WaitCommand.Request.In, is WaitCommand.Request.Watch -> {
                // A Code project's conversation never gets here: NativeOffloadServer refuses its host tools
                // (CodeShellHostTools), senko-wait included.
                if (parsed is WaitCommand.Request.Watch) {
                    // The rule the check will run under, so a check that could never run is refused now.
                    WaitPlanner.deniedCommand(parsed.until, OffloadGate::backgroundRefusal)?.let { denied ->
                        return NativeOffloadResult(2, "senko-wait: the check can't use $denied because its permission is not \"Allow\". Use a plain command or allow $denied in Settings.\n")
                    }
                }
                val store = WaitStore.get(context)
                WaitPlanner.admit(store.all(), store.resumes(sessionId, now), sessionId, now)?.let { return NativeOffloadResult(2, it + "\n") }
                val (wait, exact) = WaitScheduler.create(context, sessionId, parsed)
                waitJson(wait)
                    .put("delivery", if (exact) "exact" else "approximate")
                    .put("instruction", INSTRUCTION)
            }
            WaitCommand.Request.ListAll -> {
                val waits = WaitStore.get(context).forSession(sessionId)
                JSONObject().put("waits", JSONArray(waits.map { waitJson(it) })).put("count", waits.size)
            }
            is WaitCommand.Request.Cancel -> {
                val gone = WaitScheduler.cancel(context, sessionId, parsed.id)
                if (parsed.id != null && gone.isEmpty()) return NativeOffloadResult(1, "senko-wait: no wait ${parsed.id} in this chat\n")
                JSONObject().put("cancelled", JSONArray(gone))
            }
        }
        return NativeOffloadResult(0, OffloadOutput.formatBody(body.toString(2), args) + "\n")
    }

    private fun iso(sec: Long) = DateTimeFormatter.ISO_OFFSET_DATE_TIME.format(Instant.ofEpochSecond(sec).atZone(ZoneId.systemDefault()))

    private fun waitJson(w: Wait) = JSONObject()
        .put("id", w.id).put("kind", w.kind).put("note", w.note).put("next_at", iso(w.nextAt))
        .apply { w.deadline?.let { put("deadline", iso(it)) }; w.until?.let { put("until", it) } }

    private companion object {
        const val INSTRUCTION = "End your turn now. This chat resumes automatically; do not wait or poll in this turn."
        const val HELP = """senko-wait — pause this chat and resume it later

Usage:
  senko-wait in <duration> --note <text>        Resume after 30s..7d (e.g. 10m, 2h, 1d12h)
  senko-wait watch --every <duration> --for <duration> --until <command> --note <text>
                                                Run <command> every 5m..24h; resume when it exits 0,
                                                or when --for (max 7d) runs out
  senko-wait list                               This chat's active waits
  senko-wait cancel <id> | --all
After in/watch, end your turn: the chat resumes on its own with a "⏰ Wait finished" message.
"""
    }
}
