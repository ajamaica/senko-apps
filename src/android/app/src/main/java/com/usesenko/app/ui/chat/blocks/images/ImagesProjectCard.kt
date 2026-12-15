package com.usesenko.app.ui.chat.blocks.images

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
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ui.ImagesActivity
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.UUID

object ImagesProjectRenderer : RichBlockRenderer {
    override val language = "image-project"
    override val maxBytes = 4096
    @Composable override fun Render(body: String): Boolean = ImagesProjectCard(body)
}

data class ImagesProjectBlock(val id: UUID, val title: String, val width: Int, val height: Int) {
    companion object {
        fun parse(body: String): ImagesProjectBlock? = runCatching {
            require(body.toByteArray(Charsets.UTF_8).size <= 4096)
            val value = JSONObject(body)
            val path = value.getString("path")
            val prefix = "/var/senko/shared/Images/"
            require(path.startsWith(prefix) && path.endsWith(".pcraft"))
            val id = UUID.fromString(path.removePrefix(prefix).removeSuffix(".pcraft"))
            val title = value.getString("title")
            val width = value.getInt("width"); val height = value.getInt("height")
            require(title.isNotBlank() && title.length <= 120 && width in 1..16384 && height in 1..16384)
            ImagesProjectBlock(id,title,width,height)
        }.getOrNull()
    }
}

@Composable
fun ImagesProjectCard(body: String): Boolean {
    val block = remember(body) { ImagesProjectBlock.parse(body) } ?: return false
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp).senkoCard().padding(16.dp).testTag("image-project.card")) {
        Text(block.title,style = MaterialTheme.typography.titleSmall,maxLines = 1)
        Text("${block.width} × ${block.height} · Editable project",style = MaterialTheme.typography.bodySmall,color = MaterialTheme.colorScheme.onSurfaceVariant)
        error?.let { Text(it,color = MaterialTheme.colorScheme.error,style = MaterialTheme.typography.bodySmall) }
        SenkoActionButton("Open Image", Icons.AutoMirrored.Filled.OpenInNew, onClick = {
            busy = true
            scope.launch {
                try {
                    val model = ImagesModel.get(context.applicationContext as Application)
                    withContext(Dispatchers.IO) { model.submit { model.openForAgent(block.id) }.get() }
                    context.startActivity(Intent(context,ImagesActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                } catch (e: Exception) { error = e.cause?.message ?: e.message }
                finally { busy = false }
            }
        }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !busy,
            modifier = Modifier.testTag("image-project.card.open"))
    }
    return true
}
