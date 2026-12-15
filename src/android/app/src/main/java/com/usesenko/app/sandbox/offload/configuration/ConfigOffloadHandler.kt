package com.usesenko.app.sandbox.offload

import com.usesenko.app.config.ConfigBridge
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.RustRuntimeJob
import com.usesenko.app.sandbox.SandboxKernel
import org.json.JSONArray
import org.json.JSONObject

/** CLI adapter; configuration validation and confirmation remain in ConfigBridge. */
class ConfigOffloadHandler(private val runtime: RustRuntimeJob? = null) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS)
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, ConfigCommandHelp.text)
        val result = if (args.positional.isEmpty()) dispatch(request, args) else try {
            dispatch(request, args)
        } catch (error: Throwable) {
            AppLogger.warning("ConfigOffload", "uncaught: ${error.message}")
            response(failure("internal", error.message ?: "unknown error"))
        }
        // Unknown commands append help after formatting their JSON error envelope.
        val hasHelp = result.output.endsWith(ConfigCommandHelp.text)
        val body = if (hasHelp) result.output.removeSuffix(ConfigCommandHelp.text) else result.output
        val appendix = if (hasHelp) ConfigCommandHelp.text.trimEnd() + "\n" else ""
        return result.copy(output = OffloadOutput.formatBody(body.trimEnd(), args) + "\n" + appendix)
    }

    private fun dispatch(request: NativeOffloadRequest, args: OffloadArgs): NativeOffloadResult {
        val operands = args.positional
        val command = operands.firstOrNull() ?: "list-topics"
        val target = operands.getOrNull(1)
        return when (command) {
            "list-topics" -> {
                if (!ConfigBridge.isEnabled()) response(ConfigBridge.disabledErrorEnvelope())
                else discovery(command, JSONObject().put("topics", ConfigBridge.allTopics()))
            }
            "topic-help" -> {
                if (target == null) invalid("topic-help <topic> requires a topic name. Use list-topics to see available topics.")
                else if (!ConfigBridge.isEnabled()) response(ConfigBridge.disabledErrorEnvelope())
                else discovery(command, JSONObject().put("topic", target).put("fields", ConfigBridge.fieldsForTopic(target)))
            }
            "get" -> {
                if (target == null) invalid("get <path> requires a field path.")
                else response(ConfigBridge.readField(
                    target, args.get("filter", "f"),
                    (args.getInt("page", "p") ?: 0).coerceAtLeast(0),
                    (args.getInt("page-size", "s") ?: 0).coerceAtLeast(0),
                ))
            }
            "set", "add" -> writeOne(command, target, operands.getOrNull(2), args, request)
            "set-batch" -> {
                if (target == null) invalid("set-batch expects a JSON array argument with elements {\"path\":..., \"value_json\":...}.")
                else {
                    val items = try { JSONArray(target) } catch (_: Exception) { null }
                    when {
                        items == null -> invalid("set-batch payload is not a JSON array.")
                        items.length() == 0 -> invalid("Empty batch.")
                        else -> write(items, args)
                    }
                }
            }
            "audit-list" -> response(ConfigBridge.auditList((args.getInt("limit") ?: 100).coerceIn(1, 1000), args.get("scope")))
            "audit-get" -> if (target == null) invalid("audit-get <audit-id> requires an id.") else response(ConfigBridge.auditGet(target))
            "audit-revert" -> if (target == null) invalid("audit-revert <audit-id> requires an id.") else response(
                ConfigBridge.auditRevert(target, args.get("actor") ?: "agent-revert", args.get("session"), false)
            )
            else -> invalid("Unknown subcommand '$command'. Use --help.").let { it.copy(output = it.output + ConfigCommandHelp.text) }
        }
    }

    private fun writeOne(
        command: String, target: String?, positionalValue: String?, args: OffloadArgs, request: NativeOffloadRequest,
    ): NativeOffloadResult {
        val filePath = args.get("file")
        if (target == null || (positionalValue == null && filePath == null)) {
            val reason = if (command == "set")
                "set <path> <value-json> requires both arguments (or use: set <path> --file <path-to-value-json>)."
            else "add <topic> <value-json> requires both arguments (or use: add <topic> --file <path-to-value-json>). Example: add groups '{\"name\":\"Light\",\"entries\":[...]}'."
            return invalid(reason)
        }
        val value = if (filePath == null) positionalValue!! else {
            val job = runtime ?: request.runtime?.job
            val file = if (job != null) job.file(filePath) else SandboxKernel.resolveHostPath(filePath)
            val text = file?.let { runCatching { it.readText() }.getOrNull() }
                ?: return invalid("--file: could not read value from '$filePath'.")
            text
        }
        val path = if (command == "add") "$target.append" else target
        return write(JSONArray().put(JSONObject().put("path", path).put("value_json", value)), args)
    }

    private fun write(items: JSONArray, args: OffloadArgs) = response(
        ConfigBridge.writeFields(items, args.get("caption"), args.get("actor") ?: "agent", args.get("session"))
    )

    private fun discovery(command: String, data: JSONObject) = response(
        JSONObject().put("ok", true).put("tool", "senko-config").put("subcommand", command).put("data", data)
    )

    private fun invalid(reason: String) = response(failure("invalid_args", reason))
    private fun failure(code: String, reason: String) = JSONObject().put("ok", false).put("error", code).put("reason", reason)

    private fun response(envelope: JSONObject): NativeOffloadResult {
        val code = if (envelope.optBoolean("ok", false)) 0 else when (envelope.optString("error")) {
            "timeout" -> 124
            "user_rejected", "all_rejected" -> 125
            "permission_denied" -> 126
            else -> 1
        }
        return NativeOffloadResult(code, envelope.toString(2) + "\n")
    }
}
