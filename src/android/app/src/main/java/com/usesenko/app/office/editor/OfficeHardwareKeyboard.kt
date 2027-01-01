package com.usesenko.app.office.editor

import android.content.res.Configuration
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalConfiguration
import com.usesenko.app.BuildConfig

/**
 * Whether a hardware keyboard is attached (SPEC "Wide layout, ribbon, shortcuts and pointer" 5; plan
 * ruling 13): a QWERTY keyboard that isn't hidden, as the chat and the terminal read it. The editor's
 * Activity handles keyboard configuration changes itself, so this follows an attach or a detach at
 * once. In a debug build [OfficeHardwareKeyboardOverride] overrides it: the emulator reports whatever
 * the host machine has. iOS mirror: OfficeHardwareKeyboard.
 */
@Composable
internal fun rememberHardwareKeyboard(): Boolean {
    val configuration = LocalConfiguration.current
    if (BuildConfig.DEBUG) OfficeHardwareKeyboardOverride.attached?.let { return it }
    return configuration.keyboard == Configuration.KEYBOARD_QWERTY &&
        configuration.hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO
}

/**
 * Debug builds only: a test attaches or detaches the keyboard while the editor shows (observed, so a
 * change lays the screen out again at once, as a real attach does).
 */
internal object OfficeHardwareKeyboardOverride {
    var attached by mutableStateOf<Boolean?>(null)
}
