package com.usesenko.app.ui.chat.blocks.code

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.senko.CodeEditorDocuments
import com.usesenko.app.code.senko.CodeEditorHost
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.editor.host.DocumentRef
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The `code-project` card `senko-code open` and `ask` return: the project, and the task handed to Senko there. Open in
 * Code shows the project on Senko, where the hand-off is, as the project's chat-list row does. Registered only while
 * CodeFeature is on (RichBlockRegistry.defaultRenderers). iOS twin: Code/Senko/MainChat/CodeProjectCard.swift.
 */
data class CodeProjectCard(val id: String, val name: String, val task: String?) {
    companion object {
        const val MAX_BYTES = 4096
        /** The most of a task the card keeps (it shows three lines); the project's chat has it whole. */
        const val MAX_TASK_CHARACTERS = 600
        const val MAX_NAME_CHARACTERS = 120

        /** Null for a body over 4,096 bytes, an id that isn't a project id (a UUID), or an empty or overlong name. */
        fun parse(body: String): CodeProjectCard? = runCatching {
            require(body.toByteArray(Charsets.UTF_8).size <= MAX_BYTES)
            val value = JSONObject(body)
            val id = value.getString("id")
            require(UUID.fromString(id).toString().equals(id, ignoreCase = true))
            val name = value.getString("name")
            require(name.isNotEmpty() && name.codePointCount(0, name.length) <= MAX_NAME_CHARACTERS)
            val task = if (value.has("task") && !value.isNull("task")) value.getString("task") else null
            require((task?.let { it.codePointCount(0, it.length) } ?: 0) <= MAX_TASK_CHARACTERS + 1)
            CodeProjectCard(id, name, task)
        }.getOrNull()

        /** The fenced block the tool prints, with the task cut to [MAX_TASK_CHARACTERS]. */
        fun fence(id: String, name: String, task: String?): String {
            val card = JSONObject().put("id", id).put("name", codePoints(name, MAX_NAME_CHARACTERS))
            if (task != null) {
                val cut = codePoints(task, MAX_TASK_CHARACTERS)
                card.put("task", if (cut.length < task.length) "$cut…" else task)
            }
            return "```code-project\n" + card.toString().replace("\\/", "/") + "\n```"
        }

        /** The first [count] code points of [text] (never half a surrogate pair). */
        private fun codePoints(text: String, count: Int): String =
            if (text.codePointCount(0, text.length) <= count) text else text.substring(0, text.offsetByCodePoints(0, count))
    }
}

object CodeProjectRenderer : RichBlockRenderer {
    override val language = "code-project"
    override val maxBytes = CodeProjectCard.MAX_BYTES
    @Composable override fun Render(body: String): Boolean {
        val card = remember(body) { CodeProjectCard.parse(body) } ?: return false
        CodeProjectCardView(card)
        return true
    }
}

@Composable
fun CodeProjectCardView(project: CodeProjectCard) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var missing by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    Column(
        Modifier.fillMaxWidth().padding(bottom = 8.dp).senkoCard().heightIn(min = CARD_HEIGHT).padding(12.dp)
            .testTag("code-project.card"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.senko_mark), contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.control))
            Spacer(Modifier.width(10.dp))
            Text(project.name, style = MaterialTheme.typography.titleSmall, color = ChatColors.primaryText, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            SenkoActionButton(
                stringResource(R.string.code_card_open_in_code),
                Icons.AutoMirrored.Outlined.OpenInNew,
                onClick = {
                    if (busy) return@SenkoActionButton
                    busy = true
                    scope.launch {
                        val app = context.applicationContext
                        val ref = DocumentRef(CodeEditorHost.KIND, project.id, project.name)
                        // The registry is read off the main thread; the launch is the chat-list row's.
                        missing = !withContext(Dispatchers.IO) {
                            CodeEditorDocuments.open(ref, CodeStore.application(app)) { id -> app.startActivity(CodeEditorDocuments.intent(app, id)) }
                        }
                        busy = false
                    }
                },
                kind = SenkoActionKind.Secondary,
                size = SenkoActionSize.Compact,
                enabled = !busy,
                modifier = Modifier.testTag("code-project.card.open"),
                singleLine = true,
            )
        }
        val text = when {
            missing -> stringResource(R.string.code_project_card_missing)
            project.task != null -> project.task
            else -> stringResource(R.string.code_project_card_fallback)
        }
        Text(text, style = MaterialTheme.typography.bodySmall,
            color = if (missing) MaterialTheme.colorScheme.primary else ChatColors.secondaryText,
            maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth().testTag("code-project.card.task"))
    }
}

private val CARD_HEIGHT = 112.dp
