package com.usesenko.app.sandbox.offload

import android.content.Context
import android.util.Base64
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.sandbox.*
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Command adapter: selection, input decoding and output storage share the app's provider contracts. */
class ModelUseOffloadHandler(
    private val context: Context,
    private val providerRepository: ProviderRepository,
    private val runtime: RustRuntimeJob? = null,
) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        if (runtime == null) request.runtime?.let { return ModelUseOffloadHandler(context, providerRepository, it.job).handle(request) }
        val args = OffloadArgs(request.argv.drop(1))
        val verb = args.positional.firstOrNull() ?: return NativeOffloadResult(2, ModelUseHelp.text)
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, ModelUseHelp.text)
        return try {
            runBlocking {
                when (verb) {
                    "list", "search" -> {
                        val query = if (verb == "search") args.positional.getOrNull(1) else null
                        if (verb == "search" && query == null) return@runBlocking NativeOffloadResult(2, "senko-model-use search: no query. Usage: senko-model-use search <query>\n")
                        catalog(request, args, query)
                    }
                    "managed-mcp" -> {
                        val input = args.get("json") ?: return@runBlocking NativeOffloadResult(2, "Missing MCP request")
                        require(request.sessionId != null && providerRepository.usesSenko(request.sessionId)) { "Web tools require a chat using Senko." }
                        NativeOffloadResult(0, com.usesenko.app.managed.SenkoApiClient.get(context).managedMCP(input) + "\n")
                    }
                    "run" -> invoke(request, args)
                    else -> NativeOffloadResult(2, "senko-model-use: unknown subcommand '$verb'\n" + ModelUseHelp.text)
                }
            }
        } catch (failure: OutputPathFailure) {
            NativeOffloadResult(2, "senko-model-use run: cannot resolve --output '${failure.path}'\n")
        } catch (failure: Throwable) {
            error(1, "model_use_failed", failure.message ?: failure.javaClass.simpleName)
        }
    }

    private suspend fun catalog(request: NativeOffloadRequest, args: OffloadArgs, query: String?): NativeOffloadResult {
        val provider = args.get("provider")?.lowercase()
        val modality = args.get("modality")?.lowercase()
        val entries = providerRepository.agentLoopEntries(request.sessionId).filter { entry ->
            val instance = providerRepository.instance(entry.providerInstanceId)
            val model = entry.model
            (provider == null || model.provider.lowercase().contains(provider) || instance?.label?.lowercase()?.contains(provider) == true) &&
                (query == null || model.id.contains(query, true) || model.displayName.contains(query, true) || model.provider.contains(query, true)) &&
                (modality !in MODALITIES && modality !in DIRECTIONS || modalities(model).any { it == modality || it.startsWith("${modality}_") })
        }
        val rows = JSONArray(entries.map { entry -> com.usesenko.app.offload.ModelUseManager.entryDict(entry, providerRepository.instance(entry.providerInstanceId)) })
        val result = JSONObject().put("models", rows).put("count", rows.length())
        query?.let { result.put("query", it) }
        if (entries.isEmpty()) result.put("hint", "No models available. Go to Settings > Model Groups to add models that the agent can use.")
        if (entries.isNotEmpty()) result.put("usage", ModelUseHelp.usage)
        return json(result)
    }

    private suspend fun invoke(request: NativeOffloadRequest, args: OffloadArgs): NativeOffloadResult {
        val name = args.get("model") ?: return NativeOffloadResult(2, "--model is required. Usage: senko-model-use run --model <id_or_name>\n")
        val provider = args.get("provider")
        val entries = providerRepository.agentLoopEntries(request.sessionId)
        val visible = entries.filter { candidate ->
            val instance = providerRepository.instance(candidate.providerInstanceId)
            provider == null || instance?.id.equals(provider, true) || instance?.label.equals(provider, true)
        }
        // Exact names win; a partial id or display name still finds its model.
        val entry = visible.firstOrNull { candidate ->
            val instance = providerRepository.instance(candidate.providerInstanceId)
            candidate.id == name || candidate.model.id.equals(name, true) || candidate.model.displayName.equals(name, true) ||
                (instance != null && name.equals("${instance.label}/${candidate.model.id}", true))
        } ?: visible.firstOrNull { it.model.id.startsWith(name, true) }
            ?: visible.firstOrNull { it.model.displayName.contains(name, true) }
            ?: return error(2, "model_not_found", if (provider == null) "Model '$name' not visible to the agent. Add it in Settings > Model Groups > Available Models in Agent Loop." else "No model '$name' under provider '$provider'. Use 'senko-model-use list' to see available combinations.")
        val instance = providerRepository.instance(entry.providerInstanceId) ?: return NativeOffloadResult(2, "senko-model-use run: provider instance not found\n")
        val model = entry.model
        val destination = args.get("output")
        if (destination != null && !destination.startsWith("/")) return error(2, "invalid_output_path", "--output must be an absolute path (e.g. /var/senko/workspace/out.jpg). Got the relative path '$destination', which cannot be resolved because senko-model-use does not inherit the shell's working directory.")
        val required = when (destination?.substringAfterLast('.', "")?.lowercase()) {
            "png", "jpg", "jpeg", "webp", "gif" -> "image_output"
            "wav", "mp3", "ogg", "m4a", "aac", "flac" -> "audio_output"
            "mp4", "webm", "mov", "mkv" -> "video_output"
            else -> null
        }
        val declared = (model.outputModalities ?: emptyList()).map { it + "_output" }
        if (required != null && required !in declared) return error(2, "modality_not_supported", "Model '${model.displayName}' does not support $required. Supported modalities: ${declared.joinToString(", ")}. Use 'senko-model-use list' to find a model with the required capability.")
        val cliSystem = args.get("system") ?: args.get("system-file")?.let { read(it, request) }
        val inputPath = args.get("input")?.takeUnless { it == "-" }
        val promptPath = args.get("prompt-file")
        val prompt = args.get("prompt") ?: promptPath?.let {
            read(it, request) ?: return NativeOffloadResult(2, "senko-model-use run: cannot read --prompt-file '$it'\n")
        }
        val input = when {
            inputPath != null -> read(inputPath, request)
                ?: return NativeOffloadResult(2, "senko-model-use run: cannot read --input '$inputPath'\n")
            // Always one user message, even when the text looks like JSON.
            !prompt.isNullOrBlank() -> JSONObject().put("messages", JSONArray().put(JSONObject().put("role", "user").put("content", prompt))).toString()
            // Piped JSON passes through; piped plain text becomes one user message (see decode).
            else -> runtime?.stdin?.readBytes()?.toString(Charsets.UTF_8).orEmpty()
        }
        if (input.isBlank()) {
            return error(2, "invalid_args", "No input provided. Use one of: --input <path>, --prompt <text>, --prompt-file <path>, or pipe text/JSON via stdin.")
        }
        val decoded = try { decode(input, request) } catch (failure: IllegalArgumentException) {
            return error(2, "image_input_error", failure.message.orEmpty())
        }
        val system = listOfNotNull(cliSystem, decoded.system).joinToString("\n\n").takeIf { it.isNotEmpty() }
        val tokens = args.getInt("max-tokens") ?: 4096
        val temperature = args.getDouble("temperature")
        val options = ModelUseOptions(input)
        val audio = decoded.messages.any { it.audioParts.isNotEmpty() }
        if (audio && model.inputModalities?.contains("audio") != true) return error(2, "modality_not_supported", "Model '${model.displayName}' does not support audio_input, but the input contains an input_audio block. Use 'senko-model-use list --modality audio' to find an audio-capable model.")
        if (!providerRepository.hasAnyCredential(instance)) return error(2, "missing_api_key", "No API key configured for provider ${model.provider}.")
        val providerObject = ProviderFactory.create(instance, providerRepository.usableApiKey(instance) ?: "", model, context)
        if (audio && providerObject !is OpenAIProvider) return error(2, "audio_input_unsupported_provider", "input_audio is only supported for OpenAI-compatible providers (chat/completions and responses paths) for now; provider type '${instance.providerType.name}' would silently drop the audio.")
        if (options.passthrough.active) {
            if (providerObject !is OpenAIProvider) return error(2, "passthrough_unsupported", "passthrough mode is not supported for provider type '${instance.providerType.name}' yet — only OpenAI-compatible providers. Use the standard OpenAI input format instead.")
            val raw = options.passthrough
            val body = if (raw.bodyMode == "replace") JSONObject(raw.body) else JSONObject().put("model", model.id).put("messages", JSONArray(listOfNotNull(system?.let { JSONObject().put("role", "system").put("content", it) }) + decoded.messages.map { JSONObject().put("role", it.role.value).put("content", it.content) })).put("max_tokens", tokens).put("stream", false).apply {
                for ((key, value) in raw.body) put(key, value ?: JSONObject.NULL)
                put("model", model.id)
            }
            val response = try { providerObject.rawPassthroughRequest(raw.endpoint, raw.method, raw.headers, body.takeUnless { raw.bodyMode == "replace" && raw.body.isEmpty() }) }
                catch (failure: Throwable) { return error(1, "passthrough_failed", failure.message.orEmpty()) }
            val result = JSONObject().put("passthrough", true).put("model_id", model.id).put("http_status", response.status).put("content_type", response.contentType ?: JSONObject.NULL)
                .put("bytes", response.data.size).put("endpoint_url", response.url).put("body_mode", raw.bodyMode)
            args.get("output")?.let { output -> file(output, request, true).also { it.parentFile?.mkdirs(); it.writeBytes(response.data) }; result.put("output_file", output) }
                ?: result.put("response_text", response.data.toString(Charsets.UTF_8).take(65536))
            if (args.get("output") == null) {
                if (!response.data.toString(Charsets.UTF_8).toByteArray(Charsets.UTF_8).contentEquals(response.data)) {
                    result.remove("response_text")
                    result.put("hint", "Response is binary (${response.data.size} bytes) and no --output was given — re-run with --output <path> to save it.")
                } else if (response.data.toString(Charsets.UTF_8).length > 65536) result.put("truncated", true).put("response_text", result.getString("response_text") + "…[truncated]")
            }
            if (raw.warnings.isNotEmpty()) result.put("warnings", JSONArray(raw.warnings))
            if (response.status !in 200..299) result.put("error_hint", "Provider returned HTTP ${response.status}; the raw response body (output file or inline) is unmodified.")
            return NativeOffloadResult(if (response.status in 200..299) 0 else 1, result.toString(2) + "\n")
        }
        val extras = JSONObject()
        val warnings = mutableListOf<String>()
        if (providerObject is OpenAIProvider) {
            providerObject.chatExtraBody = options.chat.body
            providerObject.chatExtraHeaders = options.chat.headers
            providerObject.absoluteEndpointOverride = options.customEndpoint
            warnings += options.chat.warnings
            if (options.chat.body.isNotEmpty()) extras.put("extra_body_keys", JSONArray(options.chat.body.keys.toList().sorted()))
            if (options.chat.headers.isNotEmpty()) extras.put("extra_headers_keys", JSONArray(options.chat.headers.keys.toList().sorted()))
            options.customEndpoint?.let { extras.put("custom_endpoint", it) }
        }
        var imageEndpoint: String? = null
        var generated: LLMResponse? = null
        if (providerObject is OpenAIProvider && model.outputModalities?.contains("image") == true && instance.credentialType != ProviderCredential.oauth) {
            val params = options.imageConfig
            val extra = options.image
            providerObject.imageExtraBody = extra.body
            providerObject.imageExtraHeaders = extra.headers
            providerObject.imagePathOverride = extra.path
            warnings += extra.warnings
            if (extra.body.isNotEmpty()) extras.put("extra_body_keys", JSONArray(extra.body.keys.toList().sorted()))
            if (extra.headers.isNotEmpty()) extras.put("extra_headers_keys", JSONArray(extra.headers.keys.toList().sorted()))
            extra.path?.let { extras.put("endpoint_path", it) }
            val images = decoded.images.toMutableList()
            if (entry.providerInstanceId == "senko-managed") managedImageReferences(input).forEach { image(it, request)?.let(images::add) }
            val requestedMode = when (params.endpointOverride) {
                "auto" -> ImageEndpointMode.auto; "images_generations" -> ImageEndpointMode.imagesGenerations
                "chat_completions" -> ImageEndpointMode.chatCompletions; else -> null
            }
            val mode = requestedMode ?: if (!model.isTextOutput) ImageEndpointMode.imagesGenerations
                else if (instance.imageEndpointMode == ImageEndpointMode.auto) instance.imageEndpointResolved ?: ImageEndpointMode.auto
                else instance.imageEndpointMode
            // A model that also answers in text gets input images through chat, which lets it look at them.
            if (mode != ImageEndpointMode.chatCompletions && (images.isEmpty() || !model.isTextOutput)) {
                val prompt = params.prompt ?: decoded.messages.lastOrNull { it.role == LLMMessage.Role.USER }?.content.orEmpty()
                try {
                    generated = if (images.isEmpty()) providerObject.generateImage(prompt, params.n, params.size, params.quality)
                        else providerObject.editImage(prompt, images, params.n, params.size, params.quality)
                    imageEndpoint = "images_generations"
                    if (mode == ImageEndpointMode.auto) providerRepository.setImageEndpointResolved(instance.id, ImageEndpointMode.imagesGenerations)
                } catch (failure: Exception) {
                    val missing = (failure is LLMError.ProviderError || failure is LLMError.InvalidApiKey) &&
                        listOf("404", "405", "not found", "no such endpoint", "unknown endpoint", "invalid url", "method not allowed", "unsupported route").any { failure.message.orEmpty().contains(it, true) }
                    if (mode == ImageEndpointMode.auto && missing) providerRepository.setImageEndpointResolved(instance.id, ImageEndpointMode.chatCompletions)
                    else {
                        val result = JSONObject().put("error", "image_generation_failed").put("message", failure.message.orEmpty() + "\n\nHint — " + imageHint(entry))
                        if (extras.length() > 0) result.put("applied_extras", extras)
                        if (warnings.isNotEmpty()) result.put("warnings", JSONArray(warnings))
                        return NativeOffloadResult(1, result.toString(2) + "\n")
                    }
                }
            }
        }
        val response = generated ?: try { providerObject.sendMessage(decoded.messages, system, tokens, temperature, decoded.images) }
            catch (failure: Exception) {
                val hint = if (model.outputModalities?.contains("image") == true) "\n\nHint — " + imageHint(entry) else ""
                return error(1, "model_use_failed", failure.message.orEmpty() + hint)
            }
        val result = JSONObject().put("model", model.id).put("text", response.text)
        imageEndpoint?.let {
            result.put("image_endpoint", it)
            if (response.mediaAttachments.isEmpty()) result.put("warning", "Image endpoint returned no image data.")
        }
        response.usage?.let { result.put("usage", JSONObject().put("input_tokens", it.inputTokens).put("output_tokens", it.outputTokens)) }
        val output = args.get("output")
        // A media --output receives the generated bytes whichever endpoint produced them.
        val mediaFile = output?.substringAfterLast('.', "")?.lowercase() in MEDIA_EXTENSIONS
        if (output != null) {
            val target = file(output, request, true).also { it.parentFile?.mkdirs() }
            if (mediaFile && response.mediaAttachments.isNotEmpty()) {
                val media = response.mediaAttachments.first()
                target.writeBytes(media.data)
                result.put("media_files", JSONArray().put(mediaRow(output, media)))
            } else target.writeText(response.text)
            result.put("output_file", output)
        }
        if (response.mediaAttachments.isNotEmpty() && (output == null || (imageEndpoint != null && !mediaFile))) {
            val path = "/var/senko/attachments"
            val folder = file(path, request, true).also { it.mkdirs() }
            val stamp = System.currentTimeMillis() / 1000
            result.put("media_files", JSONArray(response.mediaAttachments.mapIndexed { index, media ->
                val leaf = "model-use-${model.id.replace(Regex("[^a-zA-Z0-9_.-]"), "_")}-$stamp-$index.${extension(media.mimeType)}"
                File(folder, leaf).writeBytes(media.data)
                mediaRow("$path/$leaf", media)
            }))
        }
        if (imageEndpoint != null && output != null && !mediaFile && response.mediaAttachments.isNotEmpty()) file(output, request, true).writeText(result.toString(2))
        if (extras.length() > 0) result.put("applied_extras", extras)
        if (warnings.isNotEmpty()) result.put("warnings", JSONArray(warnings))
        return json(result)
    }

    private data class Decoded(val messages: List<LLMMessage>, val system: String?, val images: List<LLMMessage.ImagePart>)
    private fun decode(input: String, request: NativeOffloadRequest): Decoded {
        val text = input.trim()
        val messages = mutableListOf<LLMMessage>()
        val systems = mutableListOf<String>()
        val images = mutableListOf<LLMMessage.ImagePart>()
        val array = runCatching { when { text.startsWith("[") -> JSONArray(text); text.startsWith("{") -> JSONObject(text).optJSONArray("messages"); else -> null } }.getOrNull()
        if (array == null) {
            if (text.isNotEmpty()) messages += LLMMessage(LLMMessage.Role.USER, text)
        } else for (index in 0 until array.length()) {
            val row = array.optJSONObject(index) ?: continue
            val role = row.optString("role", "user")
            val content = row.opt("content")
            val parts = content as? JSONArray
            val messageImages = mutableListOf<LLMMessage.ImagePart>()
            val audio = mutableListOf<LLMMessage.AudioPart>()
            val words = StringBuilder()
            if (content is String) words.append(content)
            if (parts != null) for (position in 0 until parts.length()) {
                val part = parts.optJSONObject(position) ?: continue
                when (part.optString("type")) {
                    "text" -> (part.opt("text") as? String)?.let(words::append)
                    "image_url" -> part.optJSONObject("image_url")?.optString("url")?.let { image(it, request) }?.let(messageImages::add)
                    "input_audio" -> if (role != "system") part.optJSONObject("input_audio")?.let { data ->
                        val bytes = data.optString("data"); val format = data.optString("format").ifEmpty { "wav" }.lowercase()
                        if (bytes.isNotEmpty() && format.isNotEmpty()) audio += LLMMessage.AudioPart(format, bytes)
                    }
                }
            }
            if (role == "system") { if (words.isNotEmpty()) systems += words.toString() }
            else if (words.isNotEmpty() || messageImages.isNotEmpty() || audio.isNotEmpty()) {
                messages += LLMMessage(if (role == "assistant") LLMMessage.Role.ASSISTANT else LLMMessage.Role.USER, words.toString(), audioParts = audio)
                if (role.equals("user", true)) images += messageImages
            }
        }
        return Decoded(messages, systems.joinToString("\n").takeIf { it.isNotEmpty() }, images)
    }

    private fun image(reference: String, request: NativeOffloadRequest): LLMMessage.ImagePart? {
        if (reference.isEmpty()) return null
        if (reference.startsWith("data:")) {
            val match = Regex("^data:([^;]+);base64,(.*)$", RegexOption.DOT_MATCHES_ALL).matchEntire(reference)
                ?: throw IllegalArgumentException("Malformed data: URL — expected `data:<mime>;base64,<...>`")
            return LLMMessage.ImagePart(Base64.decode(match.groupValues[2], Base64.DEFAULT), match.groupValues[1])
        }
        if (reference.startsWith("http://") || reference.startsWith("https://")) throw IllegalArgumentException("http(s):// image URLs are not supported by senko-model-use. Download first with `shell_execute` (curl/wget) into /var/senko/workspace/, then reference the local path.")
        val path = reference.removePrefix("file://")
        require(path.startsWith("/")) { "Unsupported image_url '$reference'. Use a data: URL, file:///host/path, /var/senko/<scope>/<path>, or an absolute Linux path." }
        val source = file(path, request)
        require(source.isFile) { "Image file not found at '$reference' (resolved to ${source.absolutePath})." }
        return LLMMessage.ImagePart(source.readBytes(), when (source.extension.lowercase()) { "jpg", "jpeg" -> "image/jpeg"; "webp" -> "image/webp"; "gif" -> "image/gif"; else -> "image/png" }, path)
    }
    private fun read(path: String, request: NativeOffloadRequest): String? = runCatching { file(path, request).readText() }.getOrNull()
    private class OutputPathFailure(val path: String): Exception()
    private fun file(path: String, request: NativeOffloadRequest, write: Boolean = false): File {
        if (!write) return runtime?.file(path) ?: SandboxKernel.resolveHostPath(path) ?: throw OutputPathFailure(path)
        val normalized = GuestPaths.normalize(path)
        runtime?.let { return it.file(normalized, true) }
        val scoped = Regex("^/var/senko/(attachments|offloads|workspace|browser)(/.*)?$").matchEntire(normalized)
        if (scoped != null && request.sessionId != null) {
            val folder = File(context.filesDir, "senko-sessions/${request.sessionId}/${scoped.groupValues[1]}")
            return File(folder, scoped.groupValues[2].removePrefix("/"))
        }
        return SandboxKernel.resolveHostPath(path) ?: throw OutputPathFailure(path)
    }
    private fun mediaRow(path: String, media: LLMMediaAttachment) = JSONObject().put("type", media.type.value).put("mime_type", media.mimeType).put("path", path).put("size", media.data.size)
    private fun imageHint(entry: ModelEntry): String = if (entry.providerInstanceId == "senko-managed")
        "Senko image generation accepts a prompt, size=1024x1024, 1024x1536, or 1536x1024, and quality=low, medium, high, or auto. For edits, attach the reference image in the user message. Custom endpoints, headers, and arbitrary provider parameters are not supported. Follow the error above; changing image settings will not resolve access or service errors."
        else ModelUseHelp.imageHint(entry.model.displayName)

    private fun modalities(model: LLMModel): List<String> = buildList {
        for ((values, direction) in listOf(model.inputModalities to "input", model.outputModalities to "output")) {
            for (name in values ?: listOf("text")) if (name in MODALITIES) add("${name}_$direction")
        }
    }
    private fun extension(mime: String): String = when (mime) {
        "image/png" -> "png"; "image/jpeg" -> "jpg"; "image/webp" -> "webp"; "image/gif" -> "gif";
        "audio/wav", "audio/x-wav" -> "wav"; "audio/mpeg" -> "mp3"; "audio/ogg" -> "ogg"; "video/mp4" -> "mp4"; else -> "bin"
    }
    private fun json(value: JSONObject) = NativeOffloadResult(0, value.toString(2) + "\n")
    private fun error(code: Int, kind: String, message: String) = NativeOffloadResult(code, JSONObject().put("error", kind).put("message", message).toString(2) + "\n")
    companion object {
        private val IMAGE_EXTENSIONS = setOf("png", "jpg", "jpeg", "webp", "gif")
        private val MEDIA_EXTENSIONS = IMAGE_EXTENSIONS + setOf("heic", "wav", "mp3", "m4a", "aac", "ogg", "flac", "mp4", "mov", "webm", "mkv")
        private val MODALITIES = setOf("text", "image", "audio", "video")
        private val DIRECTIONS = MODALITIES.flatMap { listOf("${it}_input", "${it}_output") }.toSet()
    }
}

internal fun managedImageReferences(inputJson: String): List<String> {
    val value = runCatching { JSONObject(inputJson) }.getOrNull() ?: return emptyList()
    val result = mutableListOf<String>()
    for (container in listOfNotNull(value, value.optJSONObject("extra_body"))) {
        for (key in listOf("image", "images")) if (container.has(key)) {
            val references = container.get(key)
            when (references) {
                is String -> result += references
                is JSONArray -> { require(references.length() > 0) { "Attach a reference image to edit." }; for (index in 0 until references.length()) { val item = references.get(index); require(item is String) { "Reference images must contain paths or data URLs." }; result += item } }
                else -> throw IllegalArgumentException("Reference images must be paths or data URLs.")
            }
        }
    }
    return result
}
