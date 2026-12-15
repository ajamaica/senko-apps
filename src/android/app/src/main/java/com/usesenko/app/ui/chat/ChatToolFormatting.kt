package com.usesenko.app.ui.chat

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.NoteAdd
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private const val BASE_BODY_SP = 16f

// Immutable, so sharing it is safe; the zone is chosen per call. ROOT keeps the digits ASCII.
private val stepTimeFormat = DateTimeFormatter.ofPattern("HH:mm:ss", Locale.ROOT)

fun formatStepTimestamp(epochMs: Long): String =
    stepTimeFormat.format(Instant.ofEpochMilli(epochMs).atZone(ZoneId.systemDefault()))

@Suppress("UNUSED_PARAMETER")
@Composable
@ReadOnlyComposable
fun toolAccentColor(toolName: String): Color = MaterialTheme.colorScheme.onSurfaceVariant

/** [size] sp, following the in-app text size through the theme's body font. */
@Composable
@ReadOnlyComposable
fun scaledSp(size: Float): TextUnit {
    val body = MaterialTheme.typography.bodyLarge.fontSize
    // style: exception (Chat content: a tool row's size follows the in-app text size through the theme's body font)
    return if (body.isSpecified) (size * (body.value / BASE_BODY_SP)).sp else size.sp
}

fun toolIconFor(toolName: String): ImageVector = when (toolName) {
    "shell_execute" -> Icons.Filled.Terminal
    "file_read" -> Icons.Filled.Description
    "file_write" -> Icons.AutoMirrored.Filled.NoteAdd
    "file_edit" -> Icons.Filled.EditNote
    "file_search" -> Icons.Filled.Search
    "file_delete" -> Icons.Filled.Delete
    "browser_use" -> Icons.Filled.Language
    "read_image" -> Icons.Filled.Image
    "memory_write", "memory_get" -> Icons.Filled.Psychology
    "web_search" -> Icons.Filled.Search
    else -> Icons.Filled.Build
}

@Composable
fun toolTitleLabel(toolName: String): String = when (toolName) {
    "shell_execute" -> stringResource(R.string.tool_label_shell)
    "file_read" -> stringResource(R.string.tool_label_read_file)
    "file_write" -> stringResource(R.string.tool_label_editor)
    "file_edit" -> stringResource(R.string.tool_label_edit_file)
    "file_delete" -> stringResource(R.string.tool_title_file_delete)
    "file_search" -> stringResource(R.string.tool_label_search)
    // A Code project's Phase 4 tools: their titles.
    "git_status" -> stringResource(R.string.tool_title_git_status)
    "git_diff" -> stringResource(R.string.tool_title_git_diff)
    "git_commit" -> stringResource(R.string.tool_title_git_commit)
    "git_push" -> stringResource(R.string.tool_title_git_push)
    "github_pr_create" -> stringResource(R.string.tool_title_github_pr_create)
    "github_checks" -> stringResource(R.string.tool_title_github_checks)
    "build_machine_run" -> stringResource(R.string.tool_title_build_machine_run)
    // A Code project's Phase 5 language-server questions.
    "lsp_diagnostics" -> stringResource(R.string.tool_title_lsp_diagnostics)
    "lsp_definition" -> stringResource(R.string.tool_title_lsp_definition)
    "lsp_references" -> stringResource(R.string.tool_title_lsp_references)
    "browser_use" -> stringResource(R.string.tool_label_browser)
    "read_image" -> stringResource(R.string.tool_label_read_image)
    "memory_write", "memory_get" -> stringResource(R.string.tool_label_memory)
    "web_search" -> stringResource(R.string.tool_label_search)
    else -> stringResource(R.string.tool_label_generic, toolName)
}

/** "0.4s", then "12s", then "2m 5s". A negative duration reads as zero. */
fun formatToolDuration(ms: Long): String {
    val locale = Locale.getDefault(Locale.Category.FORMAT)
    val elapsed = ms.coerceAtLeast(0)
    if (elapsed < 1_000) return String.format(locale, "%.1fs", elapsed / 1_000.0)
    // Rounds before the branch below, so 59.6 s reaches the minutes form.
    val seconds = elapsed / 1_000 + if (elapsed % 1_000 >= 500) 1 else 0
    return if (seconds < 60) {
        String.format(locale, "%ds", seconds)
    } else {
        String.format(locale, "%dm %ds", seconds / 60, seconds % 60)
    }
}
