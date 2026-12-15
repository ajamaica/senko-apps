package com.usesenko.app.speech

import org.json.JSONObject

/** Short spoken descriptions of tool activity, with optional caller-provided titles. */
object ToolSpeech {
    fun announcement(name: String, argsJson: String?, title: String?): String {
        val caption = title?.trim()?.takeIf { it.isNotEmpty() && it != "null" }
        val chinese = caption?.codePoints()?.anyMatch {
            Character.UnicodeScript.of(it) == Character.UnicodeScript.HAN
        } == true
        val arguments = runCatching { JSONObject(argsJson ?: "") }.getOrNull()
        fun argument(key: String): String = arguments?.optString(key)?.trim()?.takeUnless { it == "null" }.orEmpty()
        val label = when (name) {
            "shell_execute" -> if (chinese) "正在执行脚本:" else "Executing script: "
            "file_read" -> if (chinese) "正在读取文件:" else "Reading file: "
            "file_write" -> if (chinese) "正在写入文件:" else "Writing file: "
            "file_edit" -> if (chinese) "正在编辑文件:" else "Editing file: "
            "read_image" -> if (chinese) "正在读取图片:" else "Reading image: "
            "browser_use" -> if (chinese) "正在操作浏览器:" else "Using browser: "
            else -> if (chinese) "正在执行:" else "Running: "
        }
        val detail = caption?.let(::shorten) ?: when (name) {
            "file_read", "file_write", "file_edit", "read_image" -> {
                val path = argument("path")
                if (path.isEmpty()) "a file" else path.trimEnd('/').substringAfterLast('/').ifEmpty { path }
            }
            "browser_use" -> shorten(argument("action"))
            "shell_execute" -> shorten(argument("command"))
            else -> name
        }
        return label + detail
    }

    private fun shorten(value: String): String = if (value.length > 40) value.take(40) + "…" else value
}
