package com.usesenko.app.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.R
import com.usesenko.app.config.ConfigRisk
import com.usesenko.app.config.confirm.ConfigConfirmationGate
import com.usesenko.app.config.confirm.PendingConfigChange
import com.usesenko.app.config.confirm.PendingConfigChangeItem
import com.usesenko.app.ui.settings.kit.RowSwitch
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Root-level confirmation for every senko-config write, bound to
 * [ConfigConfirmationGate.pending] and mounted in [com.usesenko.app.MainActivity]
 * so it shows over any screen. Mirrors iOS `ConfigConfirmSheet`.
 *
 * Each item has its own toggle so the user can reject part of a `set-batch`.
 * Back and outside taps are ignored to force an explicit Apply or Cancel.
 */
@Composable
fun ConfigConfirmDialogHost() {
    val change by ConfigConfirmationGate.pending.collectAsState()
    change?.let { ConfigChangeReview(it) }
}

@Composable
private fun ConfigChangeReview(change: PendingConfigChange) {
    // The user's switches, as the ids that are on: a new change starts from its own rows, and a rotation keeps them.
    var approved by rememberSaveable(change.id) { mutableStateOf(ConfirmSwitches.initial(change.items)) }
    val rows = ConfirmSwitches.rows(change.items, approved)
    val approvedCount = rows.count { it.isApproved }

    SenkoDialog(
        title = if (rows.size > 1) {
            pluralStringResource(R.plurals.config_confirm_title_multiple, rows.size, rows.size)
        } else {
            stringResource(R.string.config_confirm_title_single)
        },
        text = null,
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { ConfigConfirmationGate.userReject() }),
            SenkoDialogAction(
                stringResource(if (approvedCount == 0) R.string.config_confirm_reject_all else R.string.config_confirm_apply),
                Icons.Outlined.Check, SenkoActionKind.Primary,
                enabled = rows.isNotEmpty(),
                // Every row goes back, switched on or off; the gate records the ones that are off as refused.
                onClick = { ConfigConfirmationGate.userApprove(rows) },
            ),
        ),
        // Only the two buttons answer.
        onDismiss = {},
        properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false),
    ) {
            Column {
                com.usesenko.app.ui.components.ObscuredTouchGuard.Guard()
                change.caption?.takeIf { it.isNotEmpty() }?.let { caption ->
                    Text(
                        caption,
                        style = monoSmall(),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(bottom = 8.dp),
                    )
                }
                LazyColumn(
                    modifier = Modifier.heightIn(max = 320.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(rows, key = { it.id }) { row ->
                        ChangeCard(row) { on -> approved = ConfirmSwitches.set(approved, row.id, on) }
                    }
                }
            }
    }
}

/** One proposed change: what it does, where, old and new value, and a switch to leave it out. */
@Composable
private fun ChangeCard(item: PendingConfigChangeItem, onApprovedChange: (Boolean) -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.md))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        // The whole header is the switch; the drawn one only shows the value.
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .toggleable(value = item.isApproved, role = Role.Switch, onValueChange = onApprovedChange),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            VerbBadge(item.verb)
            Spacer(Modifier.width(8.dp))
            Text(
                item.displayName,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            RowSwitch(checked = item.isApproved, onCheckedChange = null)
        }

        Text(item.path, style = monoSmall(), color = MaterialTheme.colorScheme.onSurfaceVariant)

        Row(verticalAlignment = Alignment.Top) {
            if (item.oldDisplay.isNotEmpty()) {
                Text(
                    item.oldDisplay,
                    style = monoSmall(),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                )
                Spacer(Modifier.width(6.dp))
                Icon(
                    Icons.AutoMirrored.Filled.ArrowForward,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.outline,
                    modifier = Modifier.padding(top = 2.dp).size(SenkoIconSize.inline),
                )
                Spacer(Modifier.width(6.dp))
            }
            if (item.newDisplay.isNotEmpty()) {
                Text(
                    item.newDisplay,
                    style = monoSmall(),
                    color = when (item.risk) {
                        ConfigRisk.DESTRUCTIVE -> MaterialTheme.colorScheme.error
                        ConfigRisk.SENSITIVE -> MaterialTheme.colorScheme.primary
                        ConfigRisk.NORMAL -> MaterialTheme.colorScheme.onSurface
                    },
                    maxLines = 2,
                )
            }
        }

        when (item.risk) {
            ConfigRisk.DESTRUCTIVE ->
                RiskHint(stringResource(R.string.config_confirm_risk_destructive), MaterialTheme.colorScheme.error)
            ConfigRisk.SENSITIVE ->
                RiskHint(stringResource(R.string.config_confirm_risk_sensitive), MaterialTheme.colorScheme.primary)
            ConfigRisk.NORMAL -> Unit
        }
    }
}

/** The change's verb as a small filled tag, coloured by how much it takes away. */
@Composable
private fun VerbBadge(verb: String) {
    val scheme = MaterialTheme.colorScheme
    val (fill, ink) = when (verb.lowercase()) {
        "remove", "delete" -> scheme.error to scheme.onError
        "hide" -> scheme.outline to scheme.surface
        "show" -> scheme.tertiary to scheme.onTertiary
        "revert" -> scheme.secondary to scheme.onSecondary
        else -> scheme.primary to scheme.onPrimary
    }
    Box(
        Modifier
            .background(fill, RoundedCornerShape(SenkoRadius.sm))
            .padding(horizontal = 6.dp, vertical = 1.dp),
    ) {
        Text(
            verb.uppercase(),
            style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace),
            color = ink,
        )
    }
}

/** A warning line under a sensitive or destructive change. */
@Composable
private fun RiskHint(text: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.Warning, contentDescription = null, tint = color, modifier = Modifier.size(SenkoIconSize.inline))
        Spacer(Modifier.width(4.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = color)
    }
}

@Composable
private fun monoSmall() = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)

/**
 * The confirmation's switches as the ids of the rows that are on: a plain list, so it is kept in saved state and a
 * rotation does not turn every switch back to how the change arrived.
 */
internal object ConfirmSwitches {
    fun initial(items: List<PendingConfigChangeItem>): ArrayList<String> = ArrayList(items.filter { it.isApproved }.map { it.id })

    /** [approved] with the row [id] switched on or off; an id that is not a row of the change is ignored by [rows]. */
    fun set(approved: ArrayList<String>, id: String, on: Boolean): ArrayList<String> =
        ArrayList(approved.filter { it != id } + if (on) listOf(id) else emptyList())

    fun rows(items: List<PendingConfigChangeItem>, approved: List<String>): List<PendingConfigChangeItem> =
        items.map { it.copy(isApproved = it.id in approved) }
}
