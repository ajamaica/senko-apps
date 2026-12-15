package com.usesenko.app.office.editor

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.res.Configuration
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.BuildConfig

/**
 * Whether a hardware keyboard is attached (SPEC "Wide layout, ribbon, shortcuts and pointer" 5; plan
 * ruling 13): a QWERTY keyboard that isn't hidden, as the chat and the terminal read it. The editor's
 * Activity handles keyboard configuration changes itself, so this follows an attach or a detach at
 * once. In a debug build the `officeHardwareKeyboard` extra ("on" / "off") overrides it: the emulator
 * reports whatever the host machine has. iOS mirror: OfficeHardwareKeyboard.
 */
@Composable
internal fun rememberHardwareKeyboard(): Boolean {
    val configuration = LocalConfiguration.current
    val context = LocalContext.current
    if (BuildConfig.DEBUG) {
        OfficeHardwareKeyboardOverride.attached?.let { return it }
        when (context.findActivity()?.intent?.getStringExtra(OfficeEditorActivity.EXTRA_HARDWARE_KEYBOARD)) {
            "on" -> return true
            "off" -> return false
        }
    }
    return configuration.keyboard == Configuration.KEYBOARD_QWERTY &&
        configuration.hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/**
 * Debug builds only: a test attaches or detaches the keyboard while the editor shows (read before the
 * intent's extra, and observed, so a change lays the screen out again at once, as a real attach does).
 */
internal object OfficeHardwareKeyboardOverride {
    var attached by mutableStateOf<Boolean?>(null)
}
