package com.usesenko.app.ui.settings

import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Gavel
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.graphics.drawable.toBitmap
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.ui.components.openExternalUrl
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.theme.SenkoBorder

@Composable
fun AboutScreen(onBack: () -> Unit, onLicenses: () -> Unit = {}) {
    val context = LocalContext.current
    SettingsPage(title = stringResource(R.string.about_title), onBack = onBack) {
        AppIdentity()
        SettingsGroup(header = stringResource(R.string.about_open_source)) {
            SettingsBlock {
                Text(
                    stringResource(R.string.about_open_source_body),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                Text(
                    stringResource(R.string.about_openminis_notice),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            NavigationRow(
                icon = Icons.Outlined.Code,
                title = stringResource(R.string.about_source_code),
                onClick = { openExternalUrl(context, SENKO_SOURCE_URL) },
            )
            // R5: the bundled notices of the Rust core and every library it links, searchable.
            NavigationRow(
                icon = Icons.Outlined.Gavel,
                title = stringResource(R.string.about_licenses),
                subtitle = stringResource(R.string.about_licenses_subtitle),
                onClick = onLicenses,
            )
        }
    }
}

/** Where the app's source is published, as GPL v3 requires the app to say. */
internal const val SENKO_SOURCE_URL = "https://github.com/ajamaica/senko-apps"

/** Launcher icon, name, version and tagline. */
@Composable
private fun AppIdentity() {
    val context = LocalContext.current
    // Through the package manager: a drawable resource painter cannot load an adaptive icon.
    val launcherIcon = remember(context) {
        val drawable = context.packageManager.getApplicationIcon(context.packageName)
        BitmapPainter(drawable.toBitmap(width = 192, height = 192).asImageBitmap())
    }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 24.dp, end = 24.dp, top = 24.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Image(
            painter = launcherIcon,
            contentDescription = null,
            modifier = Modifier
                .padding(bottom = 6.dp)
                .size(80.dp)
                .clip(CircleShape)
                .border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, CircleShape),
        )
        Text(
            stringResource(R.string.app_name),
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.semantics { heading() },
        )
        Text(
            stringResource(R.string.about_version_format, BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toString()),
            style = MaterialTheme.typography.bodyMedium,
            color = muted,
        )
        Text(
            stringResource(R.string.identity_intro_subtitle_idea),
            style = MaterialTheme.typography.bodyMedium,
            color = muted,
            textAlign = TextAlign.Center,
        )
    }
}
