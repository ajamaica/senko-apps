package com.usesenko.app.ui.chat.core

import com.usesenko.app.R

/**
 * Pill header shown for a tool call before the model's own `tool_title`
 * argument has streamed in.
 */
internal object ToolTitles {

    /** Built-in tools with a localized title. */
    private val localized: Map<String, Int> = mapOf(
        "shell_execute" to R.string.tool_title_shell_execute,
        "file_read" to R.string.tool_title_file_read,
        "file_write" to R.string.tool_title_file_write,
        "file_edit" to R.string.tool_title_file_edit,
        // A Code project's own file tools (code/senko/CodeAgentTools.kt).
        "file_search" to R.string.tool_title_file_search,
        "file_delete" to R.string.tool_title_file_delete,
        // A Code project's git, GitHub and build-machine tools (code/senko/CodeAgentTools.kt, Phase 4).
        "git_status" to R.string.tool_title_git_status,
        "git_diff" to R.string.tool_title_git_diff,
        "git_commit" to R.string.tool_title_git_commit,
        "git_push" to R.string.tool_title_git_push,
        "github_pr_create" to R.string.tool_title_github_pr_create,
        "github_checks" to R.string.tool_title_github_checks,
        "build_machine_run" to R.string.tool_title_build_machine_run,
        // A Code project's language-server questions (code/senko/CodeLspTools.kt, Phase 5 Task 10).
        "lsp_diagnostics" to R.string.tool_title_lsp_diagnostics,
        "lsp_definition" to R.string.tool_title_lsp_definition,
        "lsp_references" to R.string.tool_title_lsp_references,
        "browser_use" to R.string.tool_title_browser_use,
        "read_image" to R.string.tool_title_read_image,
        "memory_write" to R.string.tool_title_memory_write,
        "memory_get" to R.string.tool_title_memory_get,
        "web_search" to R.string.tool_title_web_search,
    )

    /**
     * Localized title for a built-in tool (resolved through [string]), else
     * the snake_case name turned into Title Case words: `my_tool` → "My Tool".
     */
    fun title(toolName: String, string: (Int) -> String): String {
        localized[toolName]?.let { return string(it) }
        return humanize(toolName)
    }

    /** `a__b_c` → "A B C"; empty segments are dropped. */
    fun humanize(snake: String): String =
        snake.split('_').filter { it.isNotEmpty() }.joinToString(" ") { word ->
            word.replaceFirstChar { it.uppercase() }
        }
}
