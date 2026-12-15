package com.usesenko.app.speech

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class ToolSpeechTest {
    private data class Case(val tool: String, val args: String?, val title: String?, val spoken: String)

    private fun args(vararg fields: Pair<String, Any>): String =
        JSONObject().apply { fields.forEach { (key, value) -> put(key, value) } }.toString()

    private fun verify(cases: List<Case>) = cases.forEach { case ->
        assertEquals(case.toString(), case.spoken, ToolSpeech.announcement(case.tool, case.args, case.title))
    }

    @Test
    fun titleIsSpokenAndPicksTheLanguage() = verify(
        listOf(
            Case("shell_execute", args("command" to "apk add py3-pip"), "install deps", "Executing script: install deps"),
            Case("shell_execute", args("command" to "apk add py3-pip"), "安装依赖包", "正在执行脚本:安装依赖包"),
            Case("file_read", args("path" to "/etc/conf"), "配置文件", "正在读取文件:配置文件"),
            Case("file_read", args(), "读取", "正在读取文件:读取"),
            Case("file_read", args(), "读", "正在读取文件:读"),
            Case("file_read", args(), "。", "Reading file: 。"),
            Case("some_new_tool", args(), "fetch the weather", "Running: fetch the weather"),
            Case("shell_execute", args("command" to "ls -la"), "   ", "Executing script: ls -la"),
        ),
    )

    @Test
    fun withoutTitleTheMainArgumentIsSpoken() = verify(
        listOf(
            Case("shell_execute", args("command" to "apk add py3-pip"), null, "Executing script: apk add py3-pip"),
            Case("file_read", args("path" to "/var/senko/shared/notes.md"), null, "Reading file: notes.md"),
            Case("file_write", args("path" to "/root/out.txt"), null, "Writing file: out.txt"),
            Case("file_edit", args("path" to "/src/Main.kt"), null, "Editing file: Main.kt"),
            Case("browser_use", args("action" to "click login"), null, "Using browser: click login"),
            Case("read_image", args("path" to "/tmp/shot.png"), null, "Reading image: shot.png"),
            Case("file_read", args("path" to "/var/dir/"), null, "Reading file: dir"),
        ),
    )

    @Test
    fun genericFallbacks() = verify(
        listOf(
            Case("file_read", args(), null, "Reading file: a file"),
            Case("file_read", args("other" to 1), null, "Reading file: a file"),
            Case("some_new_tool", args(), null, "Running: some_new_tool"),
        ),
    )

    @Test
    fun longDetailIsCutWithAnEllipsis() {
        val spoken = ToolSpeech.announcement("shell_execute", args("command" to "a".repeat(100)), null)
        assertEquals("Executing script: " + "a".repeat(40) + "…", spoken)
    }

    @Test
    fun brokenOrMissingArgumentsNeverThrow() = verify(
        listOf(
            Case("shell_execute", "{\"command\":\"apk add py", null, "Executing script: "),
            Case("file_read", "not json", null, "Reading file: a file"),
            Case("shell_execute", null, null, "Executing script: "),
        ),
    )
}
