package com.usesenko.app.code.ui

import android.graphics.drawable.Drawable
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalTextToolbar
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.TextToolbar
import androidx.compose.ui.platform.TextToolbarStatus
import androidx.compose.ui.res.stringResource
import androidx.core.content.ContextCompat
import com.usesenko.app.R

/**
 * The editor's selection menu (the system's floating text toolbar): Cut, Copy, Paste and Select all as before, plus
 * "Ask Senko" with the Senko mark while a range is selected and the project's chat is there, so the selection goes on
 * Senko's chip (iOS twin: the edit menu's Ask Senko in CodeTextView). [askSenko] answers what the item runs now, or null
 * for no item; it is read each time the menu shows.
 */
internal class CodeTextToolbar(private val view: View, private val askLabel: String, private val askSenko: () -> (() -> Unit)?,
                               /** The language-server commands offered now (Phase 5: definition, references, rename, actions, format), in order. */
                               private val commands: () -> List<Pair<String, () -> Unit>> = { emptyList() }) : TextToolbar {
    private var mode: ActionMode? = null
    private var rect = Rect.Zero
    private var copy: (() -> Unit)? = null
    private var paste: (() -> Unit)? = null
    private var cut: (() -> Unit)? = null
    private var selectAll: (() -> Unit)? = null
    private var ask: (() -> Unit)? = null
    private var extra: List<Pair<String, () -> Unit>> = emptyList()

    override var status: TextToolbarStatus = TextToolbarStatus.Hidden
        private set

    override fun showMenu(rect: Rect, onCopyRequested: (() -> Unit)?, onPasteRequested: (() -> Unit)?,
                          onCutRequested: (() -> Unit)?, onSelectAllRequested: (() -> Unit)?) {
        this.rect = rect
        copy = onCopyRequested
        paste = onPasteRequested
        cut = onCutRequested
        selectAll = onSelectAllRequested
        ask = askSenko()
        extra = commands()
        val shown = mode
        if (shown == null) {
            status = TextToolbarStatus.Shown
            mode = view.startActionMode(callback, ActionMode.TYPE_FLOATING)
        } else {
            shown.invalidate()
            shown.invalidateContentRect()
        }
    }

    override fun hide() {
        status = TextToolbarStatus.Hidden
        mode?.finish()
        mode = null
    }

    private val askIcon: Drawable? by lazy { ContextCompat.getDrawable(view.context, R.drawable.senko_mark) }

    private val callback = object : ActionMode.Callback2() {
        override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean = fill(menu)

        override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean {
            menu.clear()
            fill(menu)
            return true
        }

        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            val action = when (item.itemId) {
                CUT -> cut
                COPY -> copy
                PASTE -> paste
                SELECT_ALL -> selectAll
                ASK -> ask?.let { run -> { hide(); run() } }
                in EXTRA until EXTRA + extra.size -> extra[item.itemId - EXTRA].second.let { run -> { hide(); run() } }
                else -> null
            } ?: return false
            action()
            return true
        }

        override fun onDestroyActionMode(mode: ActionMode) {
            this@CodeTextToolbar.mode = null
            status = TextToolbarStatus.Hidden
        }

        override fun onGetContentRect(mode: ActionMode, view: View, outRect: android.graphics.Rect) {
            outRect.set(rect.left.toInt(), rect.top.toInt(), rect.right.toInt(), rect.bottom.toInt())
        }
    }

    private fun fill(menu: Menu): Boolean {
        cut?.let { menu.add(Menu.NONE, CUT, 0, android.R.string.cut).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM) }
        copy?.let { menu.add(Menu.NONE, COPY, 1, android.R.string.copy).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM) }
        paste?.let { menu.add(Menu.NONE, PASTE, 2, android.R.string.paste).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM) }
        selectAll?.let { menu.add(Menu.NONE, SELECT_ALL, 3, android.R.string.selectAll).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM) }
        ask?.let {
            menu.add(Menu.NONE, ASK, 4, askLabel).setIcon(askIcon).setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
        }
        extra.forEachIndexed { index, (label, _) ->
            menu.add(Menu.NONE, EXTRA + index, 5 + index, label).setShowAsAction(MenuItem.SHOW_AS_ACTION_NEVER)
        }
        return true
    }

    private companion object {
        const val CUT = 1
        const val COPY = 2
        const val PASTE = 3
        const val SELECT_ALL = 4
        const val ASK = 5
        const val EXTRA = 100
    }
}

/**
 * Gives [content] (the editor) [CodeTextToolbar], whose Ask Senko runs [askSenko] while it answers non-null. The menu
 * goes with the editor.
 */
@Composable
internal fun ProvideCodeTextToolbar(askSenko: () -> (() -> Unit)?, commands: () -> List<Pair<String, () -> Unit>> = { emptyList() },
                                    content: @Composable () -> Unit) {
    val view = LocalView.current
    val label = stringResource(R.string.code_cmd_ask_senko)
    val current = rememberUpdatedState(askSenko)
    val extra = rememberUpdatedState(commands)
    val toolbar = remember(view, label) { CodeTextToolbar(view, label, { current.value() }, { extra.value() }) }
    DisposableEffect(toolbar) { onDispose { toolbar.hide() } }
    CompositionLocalProvider(LocalTextToolbar provides toolbar, content = content)
}
