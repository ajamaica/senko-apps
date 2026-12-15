package com.usesenko.app.ui.terminal.canvas

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.text.InputType
import android.util.AttributeSet
import android.view.KeyEvent
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView

class TerminalInputController {
    var editText: TerminalInputEditText? = null
    val isFocused: Boolean get() = editText?.isFocused == true
    fun requestFocus() {
        editText?.let { field ->
            field.requestFocus()
            field.context.getSystemService(InputMethodManager::class.java)
                .showSoftInput(field, InputMethodManager.SHOW_IMPLICIT)
        }
    }
    fun clearFocus() {
        editText?.let { field ->
            field.clearFocus()
            field.context.getSystemService(InputMethodManager::class.java)
                .hideSoftInputFromWindow(field.windowToken, 0)
        }
    }
}

@Composable
fun rememberTerminalInputController(): TerminalInputController = remember { TerminalInputController() }

@Composable
fun TerminalInputView(
    onInput: (ByteArray) -> Unit,
    applicationCursorKeys: Boolean,
    modifier: Modifier,
    controller: TerminalInputController,
    /** Whether the shell asked for bracketed paste: a keyboard's multi-line commit is sent as a paste. */
    bracketedPaste: () -> Boolean = { false },
) {
    DisposableEffect(controller) {
        onDispose { controller.editText = null }
    }
    AndroidView(
        modifier = modifier,
        factory = { context ->
            TerminalInputEditText(context).apply {
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
                    InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
                setTextColor(Color.TRANSPARENT)
                setBackgroundColor(Color.TRANSPARENT)
                setPadding(0, 0, 0, 0)
            }
        },
        update = { field ->
            field.bind(onInput, { applicationCursorKeys }, bracketedPaste)
            controller.editText = field
        },
    )
}

@SuppressLint("AppCompatCustomView")
class TerminalInputEditText @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : EditText(context, attrs) {
    private var transmit: (ByteArray) -> Unit = {}
    private var applicationKeys: () -> Boolean = { false }
    private var bracketedPaste: () -> Boolean = { false }
    init {
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        isCursorVisible = false
        isFocusableInTouchMode = true
        setText("")
        setSelection(0)
    }
    fun bind(onInput: (ByteArray) -> Unit, appCursorMode: () -> Boolean, bracketed: () -> Boolean = { false }) {
        transmit = onInput
        applicationKeys = appCursorMode
        bracketedPaste = bracketed
    }

    /** Text the keyboard committed: a multi-character commit with a line break or control is a paste (TerminalInput.committed). */
    private fun commit(text: CharSequence?) {
        if (!text.isNullOrEmpty()) transmit(com.usesenko.app.sandbox.sessions.TerminalInput.committed(text.toString(), bracketedPaste()))
    }
    private fun emit(text: CharSequence?) {
        if (!text.isNullOrEmpty()) transmit(text.toString().toByteArray(Charsets.UTF_8))
    }
    private fun key(keyCode: Int, event: KeyEvent): Boolean {
        val sequence = when (keyCode) {
            KeyEvent.KEYCODE_ENTER -> "\r"
            KeyEvent.KEYCODE_DEL -> "\u007f"
            KeyEvent.KEYCODE_FORWARD_DEL -> "\u001b[3~"
            KeyEvent.KEYCODE_TAB -> "\t"
            KeyEvent.KEYCODE_ESCAPE -> "\u001b"
            KeyEvent.KEYCODE_MOVE_HOME -> "\u001b[H"
            KeyEvent.KEYCODE_MOVE_END -> "\u001b[F"
            KeyEvent.KEYCODE_PAGE_UP -> "\u001b[5~"
            KeyEvent.KEYCODE_PAGE_DOWN -> "\u001b[6~"
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                val suffix = when (keyCode) {
                    KeyEvent.KEYCODE_DPAD_UP -> 'A'
                    KeyEvent.KEYCODE_DPAD_DOWN -> 'B'
                    KeyEvent.KEYCODE_DPAD_LEFT -> 'D'
                    else -> 'C'
                }
                "\u001b${if (applicationKeys()) 'O' else '['}$suffix"
            }
            else -> null
        }
        if (sequence != null) { emit(sequence); return true }
        val codePoint = event.unicodeChar
        if (codePoint > 0) {
            val text = String(Character.toChars(codePoint))
            emit(if (event.isAltPressed) "\u001b$text" else text)
            return true
        }
        return false
    }
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean =
        key(keyCode, event) || super.onKeyDown(keyCode, event)

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
            InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_ACTION_NONE
        return object : BaseInputConnection(this, false) {
            override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean { commit(text); return true }
            override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean { commit(text); return true }
            override fun finishComposingText(): Boolean = true
            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
                repeat(beforeLength.coerceAtLeast(0)) { transmit(byteArrayOf(127)) }
                return true
            }
            override fun sendKeyEvent(event: KeyEvent): Boolean =
                if (event.action == KeyEvent.ACTION_DOWN) key(event.keyCode, event) else true
            override fun performEditorAction(actionCode: Int): Boolean { emit("\r"); return true }
        }
    }
}
