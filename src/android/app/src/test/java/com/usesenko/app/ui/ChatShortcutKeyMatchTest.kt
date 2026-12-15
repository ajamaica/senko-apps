package com.usesenko.app.ui

import android.view.KeyEvent
import com.usesenko.app.ui.navigation.ChatPanePolicy
import com.usesenko.app.ui.navigation.ChatPanePolicy.Shortcut
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Hardware-keyboard chords on the chat pane: Cmd/Ctrl+N new chat, Cmd/Ctrl+F search. */
class ChatShortcutKeyMatchTest {

    private fun code(letter: Char) = KeyEvent.KEYCODE_A + (letter - 'A')

    private fun press(letter: Char, down: Boolean = true, ctrl: Boolean = false, meta: Boolean = false) =
        ChatPanePolicy.shortcut(code(letter), down, ctrl, meta)

    @Test
    fun `meta chords open a draft or search`() {
        assertEquals(Shortcut.Draft, press('N', meta = true))
        assertEquals(Shortcut.Search, press('F', meta = true))
    }

    @Test
    fun `ctrl chords do the same`() {
        assertEquals(Shortcut.Draft, press('N', ctrl = true))
        assertEquals(Shortcut.Search, press('F', ctrl = true))
    }

    @Test
    fun `bare letters are ordinary typing`() {
        assertNull(press('N'))
        assertNull(press('F'))
    }

    @Test
    fun `key up never fires`() {
        assertNull(press('N', down = false, meta = true))
        assertNull(press('F', down = false, meta = true))
    }

    @Test
    fun `other meta chords are left to the system and the text field`() {
        for (letter in listOf('A', 'C', 'V', 'X', 'Z', 'S')) {
            assertNull("Meta+$letter", press(letter, meta = true))
        }
    }
}
