package com.usesenko.app.ui.chat

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.HourglassTop
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.wait.Wait
import com.usesenko.app.wait.WaitScheduler
import com.usesenko.app.wait.WaitStore
import java.text.DateFormat
import java.util.Date

/** This chat's waits, soonest first; empty when it has none. */
@Composable
internal fun rememberSessionWaits(sessionId: String): List<Wait> {
    val context = LocalContext.current
    val store = remember { WaitStore.get(context) }
    val waits by store.waits.collectAsState()
    return waits.filter { it.sessionId == sessionId }.sortedBy { it.nextAt }
}

/** "Resumes 3:40 PM" for a timed wait; the next check and the deadline for a watch. */
internal fun waitLine(context: Context, wait: Wait): String {
    val time = DateFormat.getTimeInstance(DateFormat.SHORT)
    val dateTime = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT)
    return if (wait.kind == "in") {
        context.getString(R.string.wait_banner_in, time.format(Date(wait.nextAt * 1000)))
    } else {
        context.getString(R.string.wait_banner_watch, time.format(Date(wait.nextAt * 1000)), dateTime.format(Date((wait.deadline ?: wait.nextAt) * 1000)))
    }
}

/** An hourglass for a timed wait, an eye for a watch (the glyphs the banner once drew as emoji). */
internal fun waitIcon(wait: Wait): ImageVector = if (wait.kind == "in") Icons.Outlined.HourglassTop else Icons.Outlined.Visibility

/** Every wait of the chat with its own Cancel, and Cancel All when there are several: what a tap on the wait banner opens. */
@Composable
internal fun WaitList(sessionId: String, waits: List<Wait>) {
    val context = LocalContext.current
    Column(Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
        waits.forEach { wait ->
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(wait.note + " — " + waitLine(context, wait), Modifier.weight(1f), style = SenkoType.footnote,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                SenkoActionButton(stringResource(R.string.wait_banner_cancel), Icons.Outlined.Close,
                    { WaitScheduler.cancel(context, sessionId, wait.id) }, SenkoActionKind.Secondary, SenkoActionSize.Compact)
            }
        }
        if (waits.size > 1) {
            SenkoActionButton(stringResource(R.string.wait_banner_cancel_all), Icons.Outlined.Close,
                { WaitScheduler.cancel(context, sessionId, null) }, SenkoActionKind.Secondary, SenkoActionSize.Compact)
        }
    }
}
