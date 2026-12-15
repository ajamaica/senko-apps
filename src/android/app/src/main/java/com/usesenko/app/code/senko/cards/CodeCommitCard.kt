package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountTree
import androidx.compose.material.icons.outlined.Verified
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * A commit Senko made (a DEBUG fixture's): its message and branch, with Push and Open PR drawn off.
 * Phase 3 draws it from debug fixtures only. iOS twin: CodeCommitCardView.swift.
 */
@Composable
fun CodeCommitCardView(card: CodeCommitCard) {
    Column(Modifier.codeCardSurface().testTag("code.card.commit"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Verified, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(8.dp))
            Text(card.message, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface, maxLines = 3)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.AccountTree, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(4.dp))
            Text(stringResource(R.string.code_card_branch, card.branch), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        CodeCardButtonRow {
            CodeCardButton(CodeCardAction.COMMIT_PUSH, enabled = false) {}
            CodeCardButton(CodeCardAction.COMMIT_OPEN_PR, enabled = false) {}
        }
    }
}
