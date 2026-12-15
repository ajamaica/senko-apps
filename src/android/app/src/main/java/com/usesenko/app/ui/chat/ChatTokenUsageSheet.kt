package com.usesenko.app.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.i18n.uppercaseForDisplay

@Composable
fun TokenUsageSheet(viewModel: ChatViewModel, onDismiss: () -> Unit) {
    var counts by remember(viewModel) { mutableStateOf(ChatViewModel.SessionTokenStats(0, 0, 0, 0, 0, 0)) }
    val window = remember(viewModel) { viewModel.currentModelContextWindow }
    val outputLimit = remember(viewModel) { viewModel.currentModelMaxOutputTokens }
    val thinking = remember(viewModel) { viewModel.thinkingInfo() }
    LaunchedEffect(viewModel) { counts = viewModel.loadSessionTokenStats() }
    StandardChatSheet(title = stringResource(R.string.token_usage_sheet_title), onDismiss = onDismiss, heightFraction = 0.5f) {
        Column(modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            TokenSection(R.string.token_usage_section_context) {
                TokenRow(R.string.token_usage_context_used, tokenCount(counts.context.toLong()))
                window?.let { TokenRow(R.string.token_usage_context_window, tokenCount(it.toLong())) }
                outputLimit?.let { TokenRow(R.string.token_usage_max_output, tokenCount(it.toLong())) }
            }
            thinking?.let {
                TokenSection(R.string.token_usage_section_thinking) {
                    TokenRow(R.string.token_usage_thinking_label, stringResource(if (it.enabled) R.string.common_on else R.string.common_off))
                    TokenRow(R.string.token_usage_thinking_level, it.level)
                    TokenRow(R.string.token_usage_thinking_supported, stringResource(if (it.supported) R.string.common_yes else R.string.common_no))
                }
            }
            TokenSection(R.string.token_usage_section_tokens) {
                TokenRow(R.string.token_usage_input_with_cache, tokenCount(counts.input + counts.cacheRead + counts.cacheWrite))
                TokenRow(R.string.token_usage_output, tokenCount(counts.output))
            }
            TokenSection(R.string.token_usage_section_cache) {
                TokenRow(R.string.token_usage_cache_read, tokenCount(counts.cacheRead))
                TokenRow(R.string.token_usage_cache_write, tokenCount(counts.cacheWrite))
            }
            TokenSection(R.string.token_usage_section_agent_loop) {
                TokenRow(R.string.token_usage_total_loops, counts.loopCount.toString())
            }
        }
    }
}

@Composable
private fun TokenSection(title: Int, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(title).uppercaseForDisplay(), style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.semantics { heading() })
        content()
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}

@Composable
private fun TokenRow(label: Int, value: String) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        Text(stringResource(label), modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
        Text(value, modifier = Modifier.padding(start = 16.dp), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
    }
}

private fun tokenCount(value: Long): String = when {
    value >= 1_000_000 -> String.format("%.1fM", value.toDouble() / 1_000_000)
    value >= 1_000 -> String.format("%.1fK", value.toDouble() / 1_000)
    else -> value.toString()
}
