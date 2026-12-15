package com.usesenko.app.sandbox.offload

/** Token-level command options; flag presence is independent of stored values. */
internal class OffloadArgs(arguments: List<String>, booleanFlags: Set<String> = emptySet()) {
    private val switches = mutableSetOf<String>()
    private val values = mutableMapOf<String, String>()
    private val operands = ArrayList<String>()
    val positional: List<String> get() = operands

    init {
        val decimal = Regex("-(?:\\d+(?:\\.\\d*)?|\\.\\d+)")
        val booleanNames = booleanFlags + OffloadOutput.OUTPUT_FLAGS
        var cursor = 0
        while (cursor < arguments.size) {
            val token = arguments[cursor++]
            when {
                token.startsWith("--") -> {
                    val option = token.substring(2)
                    val separator = option.indexOf('=')
                    if (separator >= 0) {
                        values[option.substring(0, separator)] = option.substring(separator + 1)
                    } else {
                        val following = arguments.getOrNull(cursor)
                        val consumesValue = option !in booleanNames && following != null &&
                            (!following.startsWith('-') || decimal.matches(following))
                        if (consumesValue) values[option] = arguments[cursor++]
                        else switches.add(option)
                    }
                }
                token.startsWith('-') && token.length > 1 -> switches.add(token.substring(1))
                else -> operands.add(token)
            }
        }
    }

    fun hasFlag(vararg names: String): Boolean = names.any { it in switches }
    fun get(vararg names: String): String? = names.firstNotNullOfOrNull { values[it] }
    fun getInt(vararg names: String): Int? = get(*names)?.toIntOrNull()
    fun getLong(vararg names: String): Long? = get(*names)?.toLongOrNull()
    fun getDouble(vararg names: String): Double? = get(*names)?.toDoubleOrNull()
    fun getBool(vararg names: String): Boolean? = get(*names)?.let {
        it == "1" || it.equals("true", ignoreCase = true) || it.equals("yes", ignoreCase = true)
    }
}
