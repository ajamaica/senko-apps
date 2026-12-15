package com.usesenko.app.ui.settings

import android.content.ActivityNotFoundException
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.runtime.remember

/**
 * [T-kimi-oauth] Device-code login for Kimi Code (RFC 8628): the user code
 * (tap to copy), Open verification page (a Chrome Custom Tab like the other
 * OAuth providers; no FLAG_ACTIVITY_NEW_TASK, MainActivity is singleTask) and
 * a waiting spinner while KimiOAuthManager polls the token endpoint.
 *
 * Driven by the real state from KimiOAuthManager.login's onDeviceCode
 * callback. Dismissing cancels the login coroutine (the caller wires [onCancel]).
 */
@Composable
fun KimiDeviceLogin(userCode: String, verificationUrl: String, onCancel: () -> Unit) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    // A new code in the same dialog has not been copied yet; the mark outlives a rotation.
    var copied by rememberSaveable(userCode) { mutableStateOf(false) }
    val copyLabel = stringResource(R.string.kimi_login_copy_code)
    val copiedLabel = stringResource(R.string.image_copied_toast)
    // No browser on the phone: the dialog says so; the code can still be typed on another device.
    var noBrowser by remember(userCode) { mutableStateOf(false) }

    SenkoDialog(
        title = stringResource(R.string.kimi_login_title),
        text = null,
        actions = listOf(SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onCancel)),
        onDismiss = onCancel,
    ) {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
                Text(stringResource(R.string.kimi_login_instructions), style = MaterialTheme.typography.bodyMedium)

                Surface(
                    shape = RoundedCornerShape(SenkoRadius.md),
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(role = Role.Button, onClickLabel = copyLabel) {
                            clipboard.setText(AnnotatedString(userCode))
                            copied = true
                        },
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = userCode,
                            style = MaterialTheme.typography.headlineSmall,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.Bold,
                        )
                        Icon(
                            imageVector = if (copied) Icons.Outlined.CheckCircle else Icons.Outlined.ContentCopy,
                            contentDescription = copyLabel,
                            tint = if (copied) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier
                                .size(SenkoIconSize.control)
                                .then(if (copied) Modifier.semantics { stateDescription = copiedLabel } else Modifier),
                        )
                    }
                }

                SenkoActionButton(
                    stringResource(R.string.kimi_login_open_verification), Icons.AutoMirrored.Outlined.OpenInNew,
                    onClick = {
                        noBrowser = !openVerificationPage {
                            CustomTabsIntent.Builder()
                                .setShowTitle(true)
                                .build()
                                .launchUrl(context, verificationUrl.toUri())
                        }
                    },
                    kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.fillMaxWidth(),
                )
                if (noBrowser) {
                    Text(stringResource(R.string.external_link_no_app), style = SenkoType.footnote, color = MaterialTheme.colorScheme.error)
                }

                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    SenkoSpinner(size = SenkoControl.Spinner.small)
                    Text(
                        stringResource(R.string.kimi_login_waiting),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
    }
}

/** Runs [open]; false, with nothing thrown, when no app on the phone can open the page (no browser installed). */
internal fun openVerificationPage(open: () -> Unit): Boolean = try {
    open()
    true
} catch (_: ActivityNotFoundException) {
    false
}
