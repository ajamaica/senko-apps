package com.usesenko.app.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.ui.settings.kit.SettingsItem

@Composable
fun SessionMcpsSheet(sessionId: String, mcpRepository: MCPRepository, onDismiss: () -> Unit) {
    val allServers by mcpRepository.servers.collectAsState()
    val pendingEntries by mcpRepository.pendingEntries.collectAsState()
    val servers = MCPRepository.shown(allServers.filterNot { it.isSenkoManaged }, pendingEntries)
    var revision by remember(sessionId, mcpRepository) { mutableIntStateOf(0) }
    // Repository publications and local writes both invalidate eligibility reads.
    val enabled = remember(servers, sessionId, mcpRepository, revision) {
        servers.associate { it.id to mcpRepository.isEnabledForSession(it.id, sessionId) }
    }
    var reviewing by remember(sessionId, mcpRepository) { mutableStateOf<MCPRepository.MCPServerConfig?>(null) }
    val setForChat: (String, Boolean) -> Unit = { id, value ->
        if (mcpRepository.servers.value.any { it.id == id && !it.isSenkoManaged }) {
            mcpRepository.setSessionOverride(sessionId = sessionId, mcpId = id, enabled = value)
            revision++
        }
    }
    reviewing?.let { server ->
        com.usesenko.app.ui.settings.RestoredServiceReview(
            server = server,
            mcpRepository = mcpRepository,
            onApproved = { reviewing = null; setForChat(server.id, true) },
            onDismiss = { reviewing = null },
        )
    }
    StandardChatSheet(title = stringResource(R.string.session_mcps_title), onDismiss = onDismiss) {
        LazyColumn {
            if (servers.isEmpty()) item {
                Column(modifier = Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(R.string.session_mcps_empty_title), style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.session_mcps_empty_subtitle), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            items(servers, key = { it.id }) { server ->
                val description = server.note?.trim()?.takeIf { it.isNotEmpty() } ?: MCPRepository.visibleSummary(server)
                val preview = if (description.length > 200) description.take(200) + "…" else description
                SettingsItem(userContent = true, title = server.id, subtitle = preview, icon = Icons.Outlined.Extension,
                    trailing = {
                        Switch(checked = enabled[server.id] == true, onCheckedChange = { value ->
                            // Turning on a service a restore brought in first shows it in full; the review turns it on.
                            if (value && server.id in mcpRepository.pendingApproval.value) reviewing = server
                            else setForChat(server.id, value)
                        }, modifier = Modifier.semantics { contentDescription = server.id })
                    })
            }
            item {
                Text(stringResource(R.string.session_mcps_footer), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(20.dp))
            }
        }
    }
}
