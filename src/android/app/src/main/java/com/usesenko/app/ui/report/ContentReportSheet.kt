package com.usesenko.app.ui.report

import android.util.Log
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCloseButton
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

private val REASON_LABELS = mapOf(
    ReportReason.OFFENSIVE to R.string.report_reason_offensive,
    ReportReason.SEXUAL to R.string.report_reason_sexual,
    ReportReason.VIOLENT to R.string.report_reason_violent,
    ReportReason.HARASSMENT to R.string.report_reason_harassment,
    ReportReason.MISLEADING to R.string.report_reason_misleading,
    ReportReason.OTHER to R.string.report_reason_other,
)

/** Pick a reason, optionally say more, send. The sheet closes on success with a thank-you toast; a failure is said under Send. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ContentReportSheet(draft: ContentReportDraft, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reason by remember { mutableStateOf<ReportReason?>(null) }
    var note by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    // A report that did not go out says so under the send action; the sheet stays open to try again.
    var failed by remember { mutableStateOf(false) }
    val image = draft.kind == ContentReportDraft.Kind.IMAGE
    ModalBottomSheet(
        onDismissRequest = { if (!sending) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
        modifier = Modifier.testTag("report.sheet"),
    ) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding().padding(horizontal = 20.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    stringResource(if (image) R.string.report_image_title else R.string.report_reply_title),
                    style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f),
                )
                SenkoCloseButton(onClick = onDismiss, description = stringResource(R.string.common_close))
            }
            Text(
                stringResource(if (image) R.string.report_image_body else R.string.report_reply_body),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 4.dp, bottom = 12.dp),
            )
            Column(Modifier.selectableGroup()) {
                for (option in ReportReason.entries) {
                    Row(
                        Modifier.fillMaxWidth().height(48.dp)
                            .selectable(selected = reason == option, onClick = { reason = option }, role = Role.RadioButton)
                            .testTag("report.reason.${option.wire}"),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        RadioButton(selected = reason == option, onClick = null)
                        Text(stringResource(REASON_LABELS.getValue(option)), style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
            SenkoField(
                label = stringResource(R.string.report_note_label),
                value = note,
                onValueChange = { note = it.take(ContentReports.MAX_NOTE) },
                singleLine = false,
                testTag = "report.note",
                modifier = Modifier.fillMaxWidth().padding(top = SenkoSpace.s8),
                maxLines = 5,
                minLines = 2,
            )
            Spacer(Modifier.height(16.dp))
            SenkoActionButton(
                stringResource(R.string.report_send), Icons.AutoMirrored.Outlined.Send,
                onClick = {
                    val chosen = reason ?: return@SenkoActionButton
                    sending = true
                    failed = false
                    scope.launch {
                        try {
                            ContentReports.send(context, draft, chosen, note)
                            // style: exception (System alerts, menus and lists: the sheet closes on success, so the thanks outlives it as a system toast)
                            Toast.makeText(context, R.string.report_sent_toast, Toast.LENGTH_SHORT).show()
                            onDismiss()
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            Log.w("ContentReport", "Report failed", e)
                            failed = true
                        } finally {
                            sending = false
                        }
                    }
                },
                enabled = reason != null,
                loading = sending,
                fillWidth = true,
                modifier = Modifier.fillMaxWidth().testTag("report.send"),
            )
            if (failed) {
                Text(
                    stringResource(R.string.report_failed_toast), style = SenkoType.footnote, color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.padding(top = SenkoSpace.s8),
                )
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}
