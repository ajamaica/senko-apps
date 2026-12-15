package com.usesenko.app.ui

import com.usesenko.app.ui.components.SenkoActionButton
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ExitToApp
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.db.DatabaseVersionGuard
import com.usesenko.app.ui.theme.SenkoTheme

/**
 * Shown when the data on this device came from a newer build. The database is untouched, so
 * reinstalling that build restores everything. Never offer to clear data here: it is the one
 * action that would destroy history.
 *
 * Runs in a process with no repositories, so it may touch nothing on `SenkoApp`.
 */
@Composable
fun NewerDatabaseGuidanceScreen(onExit: () -> Unit) {
    SenkoTheme {
        Surface(Modifier.fillMaxSize()) {
            Box(Modifier.safeDrawingPadding().padding(32.dp), contentAlignment = Alignment.Center) {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    val centred = TextAlign.Center
                    Text(
                        stringResource(R.string.newer_db_title),
                        style = MaterialTheme.typography.headlineSmall,
                        textAlign = centred,
                    )
                    Text(stringResource(R.string.newer_db_body), textAlign = centred)
                    Text(
                        stringResource(R.string.newer_db_versions, DatabaseVersionGuard.CODE_DB_VERSION),
                        style = MaterialTheme.typography.bodySmall,
                        textAlign = centred,
                    )
                    SenkoActionButton(stringResource(R.string.newer_db_exit), Icons.AutoMirrored.Filled.ExitToApp, onExit,
                        fillWidth = true, modifier = Modifier.fillMaxWidth())
                }
            }
        }
    }
}
