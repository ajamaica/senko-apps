package com.usesenko.app.security

import com.usesenko.app.ui.components.SenkoActionButton
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Fingerprint
import androidx.compose.material.icons.outlined.LockOpen
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.theme.SenkoIconSize

/** Sits on top of Senko until the user unlocks. Back leaves the app rather than reveal it. */
class AppLockActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                moveTaskToBack(true)
            }
        })
        setContent {
            SenkoTheme {
                AppLockScreen(onUnlocked = ::finish)
            }
        }
    }
}

@Composable
private fun AppLockScreen(onUnlocked: () -> Unit) {
    val context = LocalContext.current
    val locked by AppLock.locked.collectAsState()
    val busy by AppLock.unlocking.collectAsState()
    var needsScreenLock by remember { mutableStateOf(false) }
    var asked by rememberSaveable { mutableStateOf(false) }

    fun unlock() {
        needsScreenLock = !DeviceAuth.isAvailable(context)
        if (!needsScreenLock) AppLock.requestUnlock(context.applicationContext)
    }

    LaunchedEffect(locked) { if (!locked) onUnlocked() }
    LaunchedEffect(Unit) {
        if (!asked) {
            asked = true
            unlock()
        }
    }

    Surface(Modifier.fillMaxSize().testTag("appLock.screen"), color = MaterialTheme.colorScheme.background) {
        Column(
            Modifier.fillMaxSize().padding(32.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Icon(
                Icons.Outlined.Fingerprint,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(SenkoIconSize.hero),
            )
            Text(
                stringResource(R.string.app_lock_locked_title),
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.Bold,
            )
            if (needsScreenLock) {
                Text(
                    stringResource(R.string.app_lock_needs_screen_lock),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            SenkoActionButton(stringResource(R.string.app_lock_unlock), Icons.Outlined.LockOpen, ::unlock, enabled = !busy,
                modifier = Modifier.testTag("appLock.unlock"))
        }
    }
}
