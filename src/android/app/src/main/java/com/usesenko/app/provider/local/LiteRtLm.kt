package com.usesenko.app.provider.local

import java.lang.reflect.InvocationHandler
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.lang.reflect.Proxy
import org.json.JSONArray
import org.json.JSONObject

/**
 * LiteRT-LM 0.18.0's Kotlin API, resolved by reflection. The library is
 * compiled with Kotlin 2.4 for Java 21; this build's Kotlin 2.1 compiler and
 * JDK 17 javac refuse its classes, so it is a runtimeOnly dependency and only
 * this file names it. Every member is resolved up front, so a version bump that
 * changes a signature fails [LiteRtLmApiTest] instead of a chat. Replace with
 * direct calls once the app builds with Kotlin 2.3+ on JDK 21.
 */
internal object LiteRtLmApi {
    private const val PKG = "com.google.ai.edge.litertlm."

    fun type(name: String): Class<*> = Class.forName(PKG + name, false, LiteRtLmApi::class.java.classLoader)

    private val engine = type("Engine")
    private val engineConfig = type("EngineConfig")
    private val backend = type("Backend")
    private val conversation = type("Conversation")
    private val conversationConfig = type("ConversationConfig")
    private val contents = type("Contents")
    private val content = type("Content")
    private val contentText = type("Content\$Text")
    private val message = type("Message")
    private val toolCall = type("ToolCall")
    private val samplerConfig = type("SamplerConfig")
    private val thinkingConfig = type("ThinkingConfig")
    val messageCallback: Class<*> = type("MessageCallback")
    val openApiTool: Class<*> = type("OpenApiTool")

    val gpu = type("Backend\$GPU").getConstructor()
    val cpu = type("Backend\$CPU").getConstructor(Integer::class.java, Integer::class.java)
    val newEngineConfig = engineConfig.getConstructor(
        String::class.java, backend, backend, backend, Integer::class.java, Integer::class.java,
        String::class.java, type("ActivationDataType"),
    )
    val newEngine = engine.getConstructor(engineConfig)
    val initialize: Method = engine.getMethod("initialize")
    val closeEngine: Method = engine.getMethod("close")
    val createConversation: Method = engine.getMethod("createConversation", conversationConfig)

    val newConversationConfig = conversationConfig.getConstructor(
        contents, List::class.java, List::class.java, samplerConfig, java.lang.Boolean.TYPE, List::class.java,
        Map::class.java, type("LoraConfig"), java.lang.Boolean.TYPE, Integer::class.java, thinkingConfig,
    )
    val newSamplerConfig = samplerConfig.getConstructor(
        Integer.TYPE, java.lang.Double.TYPE, java.lang.Double.TYPE, Integer.TYPE,
    )
    val newThinkingConfig = thinkingConfig.getConstructor(java.lang.Boolean.TYPE, Integer.TYPE)
    val tool: Method = type("ToolKt").getMethod("tool", openApiTool)

    val sendMessageAsync: Method = conversation.getMethod("sendMessageAsync", message, messageCallback)
    val cancelProcess: Method = conversation.getMethod("cancelProcess")
    val closeConversation: Method = conversation.getMethod("close")
    val isAlive: Method = conversation.getMethod("isAlive")

    private val contentsCompanion = contents.getField("Companion").get(null)
    private val contentsOfText = contentsCompanion.javaClass.getMethod("of", String::class.java)
    private val contentsOfList = contentsCompanion.javaClass.getMethod("of", List::class.java)
    val contentsList: Method = contents.getMethod("getContents")
    val newText = contentText.getConstructor(String::class.java)
    val textOf: Method = contentText.getMethod("getText")
    val newToolResponse = type("Content\$ToolResponse").getConstructor(String::class.java, Any::class.java)

    private val messageCompanion = message.getField("Companion").get(null)
    private val userMessage = messageCompanion.javaClass.getMethod("user", contents)
    private val modelMessage = messageCompanion.javaClass.getMethod("model", contents, List::class.java, Map::class.java)
    private val toolMessage = messageCompanion.javaClass.getMethod("tool", contents)
    val toolCalls: Method = message.getMethod("getToolCalls")
    val channels: Method = message.getMethod("getChannels")
    val messageContents: Method = message.getMethod("getContents")
    val newToolCall = toolCall.getConstructor(String::class.java, Map::class.java)
    val toolCallName: Method = toolCall.getMethod("getName")
    val toolCallArguments: Method = toolCall.getMethod("getArguments")

    fun isText(value: Any?): Boolean = contentText.isInstance(value)
    fun contentsOf(text: String): Any = call(contentsOfText, contentsCompanion, text)
    fun contentsOf(parts: List<Any>): Any = call(contentsOfList, contentsCompanion, parts)
    fun user(contents: Any): Any = call(userMessage, messageCompanion, contents)
    fun model(contents: Any, calls: List<Any>): Any = call(modelMessage, messageCompanion, contents, calls, emptyMap<String, String>())
    fun tool(contents: Any): Any = call(toolMessage, messageCompanion, contents)

    /** Invokes [method], rethrowing the library's own exception rather than the reflection wrapper. */
    fun call(method: Method, target: Any?, vararg args: Any?): Any = try {
        method.invoke(target, *args) ?: Unit
    } catch (e: InvocationTargetException) {
        throw e.targetException
    }

    fun <T> construct(constructor: java.lang.reflect.Constructor<T>, vararg args: Any?): T = try {
        constructor.newInstance(*args)
    } catch (e: InvocationTargetException) {
        throw e.targetException
    }

    /** A proxy for one of the library's interfaces; Object methods behave as identity. */
    fun implement(type: Class<*>, handler: (String, Array<out Any?>) -> Any?): Any =
        Proxy.newProxyInstance(type.classLoader, arrayOf(type), InvocationHandler { proxy, method, args ->
            when (method.name) {
                "equals" -> proxy === args?.firstOrNull()
                "hashCode" -> System.identityHashCode(proxy)
                "toString" -> type.simpleName + "Proxy"
                else -> handler(method.name, args ?: emptyArray())
            }
        })
}

/**
 * One loaded model. Tools are declared but never run by the library (automatic
 * tool calling is off): a tool call ends the reply and Senko's agent loop
 * executes it, like the iOS Foundation Models handoff.
 */
class LiteRtLmBridge(modelPath: String, cacheDir: String, maxNumTokens: Int, private val gpu: Boolean) : AutoCloseable {
    /** One history message: a user text, a model reply with tool calls, or tool results. */
    class Turn private constructor(internal val role: Int, internal val text: String, internal val pairs: List<Pair<String, String>>) {
        fun isModel(): Boolean = role == MODEL

        companion object {
            private const val USER = 0
            private const val MODEL = 1
            private const val TOOL = 2

            fun user(text: String) = Turn(USER, text, emptyList())

            /** [toolCalls] are (name, argumentsJson). */
            fun model(text: String, toolCalls: List<Pair<String, String>>) = Turn(MODEL, text, toolCalls)

            /** [responses] are (toolName, output). */
            fun tool(responses: List<Pair<String, String>>) = Turn(TOOL, "", responses)
        }
    }

    interface Listener {
        fun onText(text: String)
        fun onThought(text: String)
        fun onToolCall(name: String, argumentsJson: String)
        fun onDone()
        fun onError(error: Throwable)
    }

    private val api = LiteRtLmApi
    private val engine: Any
    private var active: Any? = null

    init {
        val backend = if (gpu) api.construct(api.gpu) else api.construct(api.cpu, null, null)
        val config = api.construct(api.newEngineConfig, modelPath, backend, null, null, maxNumTokens, null, cacheDir, null)
        engine = api.construct(api.newEngine, config)
        try {
            api.call(api.initialize, engine)
        } catch (e: Throwable) {
            runCatching { api.call(api.closeEngine, engine) }
            throw e
        }
    }

    fun usesGpu(): Boolean = gpu

    /** Streams one reply to the last turn of [history]; earlier turns become initial messages. */
    @Synchronized
    fun generate(
        systemInstruction: String,
        history: List<Turn>,
        toolDescriptions: List<String>,
        thinking: Boolean,
        thinkingBudget: Int,
        maxOutputTokens: Int,
        temperature: Double,
        listener: Listener,
    ) {
        closeActive()
        val messages = history.map(::message).toMutableList()
        val last = messages.removeAt(messages.lastIndex)
        val tools = toolDescriptions.map { description ->
            val declaration = api.implement(api.openApiTool) { name, _ ->
                if (name == "getToolDescriptionJsonString") description
                else throw IllegalStateException("Senko runs tool calls itself")
            }
            api.call(api.tool, null, declaration)
        }
        val config = api.construct(
            api.newConversationConfig,
            api.contentsOf(systemInstruction),
            messages,
            tools,
            api.construct(api.newSamplerConfig, 40, 0.95, temperature, 0),
            false,
            null,
            mapOf("enable_thinking" to thinking),
            null,
            false,
            maxOutputTokens,
            api.construct(api.newThinkingConfig, thinking, if (thinking) thinkingBudget else 0),
        )
        val conversation = api.call(api.createConversation, engine, config)
        active = conversation
        val callback = api.implement(api.messageCallback) { name, args ->
            when (name) {
                "onMessage" -> deliver(args[0]!!, listener)
                "onDone" -> listener.onDone()
                "onError" -> listener.onError(args[0] as Throwable)
            }
            null
        }
        api.call(api.sendMessageAsync, conversation, last, callback)
    }

    /** Stops the reply in progress; its listener then receives onError. */
    @Synchronized
    fun cancel() {
        active?.takeIf { api.call(api.isAlive, it) == true }?.let { api.call(api.cancelProcess, it) }
    }

    /** Releases the conversation of a finished reply. */
    @Synchronized
    fun finish() = closeActive()

    @Synchronized
    override fun close() {
        closeActive()
        api.call(api.closeEngine, engine)
    }

    private fun closeActive() {
        active?.takeIf { api.call(api.isAlive, it) == true }?.let { api.call(api.closeConversation, it) }
        active = null
    }

    private fun deliver(message: Any, listener: Listener) {
        for (call in api.call(api.toolCalls, message) as List<*>) {
            val arguments = api.call(api.toolCallArguments, call) as Map<*, *>
            listener.onToolCall(api.call(api.toolCallName, call) as String, JSONObject(arguments).toString())
        }
        val thought = (api.call(api.channels, message) as Map<*, *>)["thought"] as? String
        if (!thought.isNullOrEmpty()) listener.onThought(thought)
        val text = (api.call(api.contentsList, api.call(api.messageContents, message)) as List<*>)
            .filter(api::isText).joinToString("") { api.call(api.textOf, it) as String }
        if (text.isNotEmpty()) listener.onText(text)
    }

    private fun message(turn: Turn): Any = when {
        turn.isModel() -> api.model(text(turn.text), turn.pairs.map { (name, json) ->
            api.construct(api.newToolCall, name, toMap(JSONObject(json.ifBlank { "{}" })))
        })
        turn.pairs.isNotEmpty() -> api.tool(api.contentsOf(turn.pairs.map { (name, output) ->
            api.construct(api.newToolResponse, name, output)
        }))
        else -> api.user(text(turn.text))
    }

    private fun text(value: String): Any =
        api.contentsOf(if (value.isEmpty()) emptyList() else listOf(api.construct(api.newText, value)))

    private fun toMap(json: JSONObject): Map<String, Any?> = json.keys().asSequence().associateWith { plain(json.opt(it)) }

    private fun plain(value: Any?): Any? = when (value) {
        is JSONObject -> toMap(value)
        is JSONArray -> (0 until value.length()).map { plain(value.opt(it)) }
        JSONObject.NULL -> null
        else -> value
    }
}
