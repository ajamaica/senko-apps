package com.usesenko.app.code.ui

import android.view.inputmethod.InputMethodManager
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusEventModifierNode
import androidx.compose.ui.focus.FocusState
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyInputModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.PlatformTextInputMethodRequest
import androidx.compose.ui.platform.PlatformTextInputModifierNode
import androidx.compose.ui.platform.establishTextInputSession
import com.usesenko.app.code.core.CodeEditorCommand
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/**
 * The editor's text input: while the editor has focus it holds a platform text input session whose connection is a
 * [CodeInputConnection] over [state] (a new one each time the IME restarts), and typing keys from a hardware keyboard
 * go through the same commands ([codeTypingKey]). Losing focus ends the session and drops an open composition. Place it
 * before the `focusable()` it serves.
 */
internal data class CodeTextInputElement(
    val state: CodeEditorState,
    val onCommand: (CodeEditorCommand) -> Unit,
) : ModifierNodeElement<CodeTextInputNode>() {
    override fun create() = CodeTextInputNode(state, onCommand)

    override fun update(node: CodeTextInputNode) {
        node.update(state, onCommand)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "codeTextInput"
    }
}

internal class CodeTextInputNode(
    private var state: CodeEditorState,
    private var onCommand: (CodeEditorCommand) -> Unit,
) : Modifier.Node(), PlatformTextInputModifierNode, FocusEventModifierNode, KeyInputModifierNode {
    private var session: Job? = null
    private var focused = false
    private val command: (CodeEditorCommand) -> Unit = { onCommand(it) }

    fun update(state: CodeEditorState, onCommand: (CodeEditorCommand) -> Unit) {
        this.onCommand = onCommand
        if (state !== this.state) {
            end()
            this.state = state
            state.focused = focused
            if (focused) start()
        }
    }

    override fun onFocusEvent(focusState: FocusState) {
        if (focusState.isFocused == focused) return
        focused = focusState.isFocused
        state.focused = focused
        if (focused) start() else end()
    }

    private fun start() {
        session?.cancel()
        val state = state
        session = coroutineScope.launch {
            establishTextInputSession {
                val request = PlatformTextInputMethodRequest { info ->
                    CodeInputConnection(view, state, command).also { connection ->
                        state.input?.active = false
                        state.input = connection
                        connection.configure(info)
                    }
                }
                val imm = view.context.getSystemService(InputMethodManager::class.java)
                val view = view
                state.showKeyboard = { imm?.showSoftInput(view, 0) }
                coroutineScope {
                    // Runs once the input method has started below.
                    launch { imm?.showSoftInput(view, 0) }
                    startInputMethod(request)
                }
            }
        }
    }

    private fun end() {
        session?.cancel()
        session = null
        state.input?.active = false
        state.input = null
        state.showKeyboard = {}
        // A composition left open when the editor loses focus is dropped, never committed half-converted.
        state.discardComposing()
    }

    override fun onKeyEvent(event: KeyEvent): Boolean {
        val native = event.nativeKeyEvent
        // Tab, ↑, ↓ and Esc (no modifier) belong to a showing completion list, banner or Info card first; with none
        // showing they are what they always were.
        if (native.action == android.view.KeyEvent.ACTION_DOWN && native.modifiers == 0 && native.keyCode in POPUP_KEYS &&
            state.onPopupKey(native.keyCode)) return true
        return codeTypingKey(native, state, command)
    }

    override fun onPreKeyEvent(event: KeyEvent): Boolean = false

    override fun onDetach() {
        end()
    }

    private companion object {
        val POPUP_KEYS = setOf(android.view.KeyEvent.KEYCODE_TAB, android.view.KeyEvent.KEYCODE_DPAD_UP,
            android.view.KeyEvent.KEYCODE_DPAD_DOWN, android.view.KeyEvent.KEYCODE_ESCAPE)
    }
}
