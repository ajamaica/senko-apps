package com.usesenko.app.ui.chat.blocks.decks

import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import android.app.Application
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.usesenko.app.decks.DeckActivity
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.UUID

object DeckProjectRenderer: RichBlockRenderer {
    override val language = "slide-project"
    override val maxBytes = 4096
    @Composable override fun Render(body: String): Boolean = DeckProjectCard(body)
}
data class DeckProjectBlock(val id: UUID,val title: String,val slides: Int) {
    companion object {
        fun parse(body: String): DeckProjectBlock? = runCatching {
            require(body.toByteArray(Charsets.UTF_8).size <= 4096)
            val value = JSONObject(body); val path = value.getString("path"); val prefix = com.usesenko.app.decks.DeckModel.AGENT_PREFIX; val suffix = ".deckcraft"
            require(path.startsWith(prefix) && path.endsWith(suffix))
            val id = UUID.fromString(path.removePrefix(prefix).removeSuffix(suffix)); val title = value.getString("title"); val slides = value.getInt("slides")
            require(title.isNotBlank() && title.length <= 120 && slides in 0..2000); DeckProjectBlock(id,title,slides)
        }.getOrNull()
    }
}
@Composable
fun DeckProjectCard(body: String): Boolean {
    val block = remember(body) { DeckProjectBlock.parse(body) } ?: return false
    val context = LocalContext.current; val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp).senkoCard().padding(16.dp).testTag("slide-project.card")) {
        Text(block.title,style = MaterialTheme.typography.titleSmall,maxLines = 1)
        Text("${block.slides} slides · Editable presentation",style = MaterialTheme.typography.bodySmall,color = MaterialTheme.colorScheme.onSurfaceVariant)
        error?.let { Text(it,color = MaterialTheme.colorScheme.error,style = MaterialTheme.typography.bodySmall) }
        SenkoActionButton("Open Slides", Icons.AutoMirrored.Filled.OpenInNew, onClick = {
            busy = true; scope.launch {
                try {
                    val model = DeckModel.get(context.applicationContext as Application)
                    withContext(Dispatchers.IO) { model.submit { model.agentOpen(block.id.toString()) }.get() }
                    context.startActivity(DeckActivity.intent(context).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                } catch(e: Exception) { error = e.cause?.message ?: e.message } finally { busy = false }
            }
        }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !busy,
            modifier = Modifier.testTag("slide-project.card.open"))
    }
    return true
}
