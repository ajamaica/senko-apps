package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.LocalLayoutDirection
import com.usesenko.app.R
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember

/**
 * Asked before a service a restore brought in is turned on (Connected services, a chat's services sheet): everything
 * it runs or connects to, in full and unredacted ([MCPRepository.review]), so the user approves what they read. Turn
 * on writes exactly [server] ([MCPRepository.approve]); when the waiting entry changed meanwhile, or has both a
 * command and an address, nothing is turned on and the dialog says so.
 */
@Composable
fun RestoredServiceReview(
    server: MCPRepository.MCPServerConfig,
    mcpRepository: MCPRepository,
    onApproved: () -> Unit,
    onDismiss: () -> Unit,
) {
    val review = MCPRepository.review(server)
    val both = MCPRepository.runsBoth(server)
    // Turning on can be refused when the waiting entry changed meanwhile: the dialog says so and stays open.
    var refused by remember(server) { mutableStateOf(false) }
    SenkoDialog(
        title = stringResource(R.string.mcp_review_title, review.name),
        text = null,
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Filled.Close, tag = "mcp.restored.review.cancel", onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.mcp_review_turn_on), Icons.Filled.Check, SenkoActionKind.Primary, enabled = !both,
                tag = "mcp.restored.review.turnOn", onClick = {
                    if (mcpRepository.approve(server.id, server)) onApproved() else refused = true
                }),
        ),
        onDismiss = onDismiss,
    ) {
        Column(
            Modifier.heightIn(max = 480.dp).verticalScroll(rememberScrollState()).testTag("mcp.restored.review"),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
        ) {
            Text(stringResource(if (both) R.string.mcp_review_refused else R.string.mcp_review_message), style = SenkoType.body,
                color = if (both) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            if (refused) Text(stringResource(R.string.mcp_review_not_turned_on), style = SenkoType.body, color = MaterialTheme.colorScheme.error)
            review.command?.let { ReviewValues(stringResource(R.string.mcp_form_command), listOf(it)) }
            if (review.arguments.isNotEmpty()) ReviewValues(stringResource(R.string.mcp_review_arguments), review.arguments)
            review.address?.let { ReviewValues(stringResource(R.string.mcp_form_url), listOf(it)) }
            if (review.headers.isNotEmpty()) ReviewValues(stringResource(R.string.mcp_review_headers), review.headers)
            if (review.variables.isNotEmpty()) ReviewValues(stringResource(R.string.mcp_review_variables), review.variables)
            review.signIn.forEach { (kind, value) -> ReviewValues(stringResource(signInLabel(kind)), listOf(value)) }
        }
    }
}

private fun signInLabel(kind: MCPRepository.SignIn): Int = when (kind) {
    MCPRepository.SignIn.AUTHORIZATION_ENDPOINT -> R.string.mcp_form_oauth_auth_endpoint
    MCPRepository.SignIn.TOKEN_ENDPOINT -> R.string.mcp_form_oauth_token_endpoint
    MCPRepository.SignIn.CLIENT_ID -> R.string.mcp_form_oauth_client_id
    MCPRepository.SignIn.SCOPES -> R.string.mcp_form_oauth_scopes
    MCPRepository.SignIn.REDIRECT -> R.string.mcp_review_redirect
}

/** A label and its values, one per line, whole (no line limit), selectable, left to right in any language. */
@Composable
private fun ReviewValues(label: String, values: List<String>) {
    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s2)) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            SelectionContainer {
                Column {
                    values.forEach { value ->
                        Text(value, fontFamily = FontFamily.Monospace,
                            style = MaterialTheme.typography.bodySmall.copy(textDirection = TextDirection.Ltr))
                    }
                }
            }
        }
    }
}
