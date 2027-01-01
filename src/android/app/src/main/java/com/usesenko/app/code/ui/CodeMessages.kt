package com.usesenko.app.code.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.GppMaybe
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Scale
import androidx.compose.material.icons.outlined.StopCircle
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.WifiOff
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCloneFailure
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException

// The sentences Code shows for its failures. Core's CodeFailure and CodeCloneFailure carry no text; the wording is the
// approved mockups' (docs/design/code-proposal, FAILURES in mock.js). No sentence ever contains a repository address: a
// clone's address can hold a user name or password. iOS twin: Code/UI/CodeMessages.swift.

/** A clone failure's notice: its title and its sentence (the sentence of [CodeCloneFailure.NAME_TAKEN] takes the name). */
internal fun cloneFailureStrings(failure: CodeCloneFailure): Pair<Int, Int> = when (failure) {
    CodeCloneFailure.NETWORK -> R.string.code_clone_network_title to R.string.code_clone_network
    CodeCloneFailure.AUTH_REQUIRED -> R.string.code_clone_auth_title to R.string.code_clone_auth
    CodeCloneFailure.NOT_FOUND -> R.string.code_clone_not_found_title to R.string.code_clone_not_found
    CodeCloneFailure.TLS -> R.string.code_clone_tls_title to R.string.code_clone_tls
    CodeCloneFailure.UNSUPPORTED_URL -> R.string.code_clone_unsupported_title to R.string.code_clone_unsupported
    CodeCloneFailure.TOO_LARGE -> R.string.code_clone_too_large_title to R.string.code_clone_too_large
    CodeCloneFailure.NAME_TAKEN -> R.string.code_clone_name_taken_title to R.string.code_clone_name_taken
    CodeCloneFailure.CANCELLED -> R.string.code_clone_cancelled_title to R.string.code_clone_cancelled
    CodeCloneFailure.IO -> R.string.code_clone_io_title to R.string.code_clone_io
    CodeCloneFailure.HOST_KEY_UNKNOWN -> R.string.code_clone_host_key_unknown_title to R.string.code_clone_host_key_unknown
    CodeCloneFailure.HOST_KEY_CHANGED -> R.string.code_clone_host_key_changed_title to R.string.code_clone_host_key_changed
    CodeCloneFailure.OTHER -> R.string.code_clone_other_title to R.string.code_clone_other
}

/** The notice's glyph (docs/design/code/icons.md). */
internal fun cloneFailureIcon(failure: CodeCloneFailure): ImageVector = when (failure) {
    CodeCloneFailure.NETWORK -> Icons.Outlined.WifiOff
    CodeCloneFailure.AUTH_REQUIRED -> Icons.Outlined.Key
    CodeCloneFailure.NOT_FOUND -> Icons.AutoMirrored.Outlined.HelpOutline
    CodeCloneFailure.TLS -> Icons.Outlined.GppMaybe
    CodeCloneFailure.UNSUPPORTED_URL -> Icons.Outlined.Link
    CodeCloneFailure.TOO_LARGE -> Icons.Outlined.Scale
    CodeCloneFailure.NAME_TAKEN -> Icons.Outlined.ContentCopy
    CodeCloneFailure.CANCELLED -> Icons.Outlined.StopCircle
    CodeCloneFailure.IO -> Icons.Outlined.Storage
    CodeCloneFailure.HOST_KEY_UNKNOWN, CodeCloneFailure.HOST_KEY_CHANGED -> Icons.Outlined.GppMaybe
    CodeCloneFailure.OTHER -> Icons.Outlined.ErrorOutline
}

/** The test tag of a failure's notice, the iOS id: `code.clone.failure.<the engine's name>`. */
internal fun cloneFailureTag(failure: CodeCloneFailure): String = "code.clone.failure." + failure.wire

/** One sentence for a failure. A storage detail is for the log only; a clone failure reads as its notice's title. */
internal fun codeFailureString(failure: CodeFailure): Int = when (failure) {
    CodeFailure.InvalidPath -> R.string.code_failure_invalid_path
    CodeFailure.InvalidName -> R.string.code_failure_invalid_name
    CodeFailure.NameTaken -> R.string.code_failure_name_taken
    CodeFailure.Stale -> R.string.code_failure_stale
    CodeFailure.DiskChanged -> R.string.code_failure_disk_changed
    CodeFailure.NotOpen -> R.string.code_failure_not_open
    CodeFailure.ReadOnly -> R.string.code_failure_read_only
    CodeFailure.Binary -> R.string.code_failure_binary
    CodeFailure.Limit -> R.string.code_failure_limit
    CodeFailure.Busy -> R.string.code_failure_busy
    CodeFailure.OpenElsewhere -> R.string.code_failure_open_elsewhere
    CodeFailure.InUse -> R.string.code_failure_in_use
    is CodeFailure.Storage -> R.string.code_failure_storage
    is CodeFailure.Clone -> cloneFailureStrings(failure.failure).first
    CodeFailure.HostKeyUnknown -> R.string.code_failure_host_key_unknown
    CodeFailure.HostKeyChanged -> R.string.code_failure_host_key_changed
    CodeFailure.NotMirror -> R.string.code_failure_not_mirror
    CodeFailure.LinkInPath -> R.string.code_failure_link_in_path
    is CodeFailure.Dirty, is CodeFailure.Git -> com.usesenko.app.code.git.CodeGitMessages.message(failure)
}

/** Any error from Code's operations as a sentence: a [CodeFailure]'s own, or a general one (a bridge error's text is for the log). */
internal fun codeErrorString(error: Throwable): Int = when (error) {
    is CodeTabLimitException -> R.string.code_tabs_limit
    is CodeStillWorkingException -> R.string.code_still_working
    else -> (error as? CodeFailureException)?.failure?.let(::codeFailureString) ?: R.string.code_failure_storage
}

/** Opening one more tab was refused: every open tab is pinned or has unsaved edits ([CodeTabs.LIMIT]). */
class CodeTabLimitException : Exception("tab limit")
