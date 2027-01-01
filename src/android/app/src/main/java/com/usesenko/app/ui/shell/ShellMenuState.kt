package com.usesenko.app.ui.shell

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue

/**
 * Whether the shell's menu is open, and the name typed into it. An editor holds it above its layouts, so a fold or a
 * rotation keeps both.
 */
@Stable
class ShellMenuState internal constructor(open: Boolean = false, draft: ShellNameDraft? = null) {
    var open by mutableStateOf(open)
    internal var draft by mutableStateOf(draft)

    /** What the name field shows: the typed name, until the document takes another name or refuses this one. */
    fun name(document: ShellDocument, menu: ShellMenu): String = current(document, menu)?.text ?: document.name

    fun type(text: String, document: ShellDocument, menu: ShellMenu) {
        draft = ShellNameDraft(text, document.name, menu.renamesRefused, current(document, menu)?.given)
    }

    /** Renames to the typed name, once: an empty name goes back to the document's own. */
    fun commitName(document: ShellDocument, menu: ShellMenu) {
        val typed = current(document, menu) ?: return
        val rename = menu.rename
        val name = ShellMenu.acceptedName(typed.text, typed.given ?: document.name)
        if (name == null || rename == null) {
            draft = typed.given?.let { typed.copy(text = it) }
            return
        }
        draft = typed.copy(text = name, given = name)
        rename(name)
    }

    /** Commits a typed name and closes. [committing] is false for Delete, which must not rename what it deletes. */
    fun close(document: ShellDocument, menu: ShellMenu, committing: Boolean = true) {
        open = false
        if (committing) commitName(document, menu)
        draft = null
    }

    private fun current(document: ShellDocument, menu: ShellMenu) =
        draft?.takeIf { it.documentName == document.name && it.refused == menu.renamesRefused }

    internal companion object {
        val Saver = Saver<ShellMenuState, List<Any?>>(
            save = { state -> listOf(state.open) + (state.draft?.let { listOf(it.text, it.documentName, it.refused, it.given) } ?: emptyList()) },
            restore = { saved ->
                ShellMenuState(saved[0] as Boolean,
                    if (saved.size < 5) null else ShellNameDraft(saved[1] as String, saved[2] as String, saved[3] as Int, saved[4] as String?))
            },
        )
    }
}

/** A name typed over [documentName] when the app had refused [refused] names; [given] is the last one already passed on. */
internal data class ShellNameDraft(val text: String, val documentName: String, val refused: Int, val given: String?)

@Composable
fun rememberShellMenuState(): ShellMenuState = rememberSaveable(saver = ShellMenuState.Saver) { ShellMenuState() }
