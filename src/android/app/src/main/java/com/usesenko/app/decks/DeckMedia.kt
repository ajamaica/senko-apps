package com.usesenko.app.decks

import com.usesenko.app.ui.components.SenkoSliderRow

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Stop
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R

@Composable
fun DeckMediaControls(model: DeckModel) {
    val seeks = remember { mutableStateMapOf<Long,Float>() }
    Text(stringResource(R.string.deck_media_title),style = MaterialTheme.typography.titleMedium)
    model.state.optJSONArray("gifs").objects().forEach {gif ->
        val paused = gif.optBoolean("paused")
        SenkoActionButton(stringResource(if(paused) R.string.deck_media_play_named else R.string.deck_media_pause_named,gif.optString("name")),
            if(paused) Icons.Outlined.PlayArrow else Icons.Outlined.Pause,{model.command("media.gifPlay",org.json.JSONObject().put("id",gif.optLong("id")))},
            SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled=!model.busy)
    }
    model.state.optJSONObject("slide")?.optJSONArray("shapes").objects().filter { it.optString("kind") in listOf("audio","video") }.forEach { item ->
        val id = item.optLong("id"); val status = model.mediaState.optJSONArray("voices").objects().firstOrNull { it.optLong("id") == id }
        Text(item.optString("name"),style = MaterialTheme.typography.titleSmall)
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            val playing = status?.optString("state") == "playing"
            SenkoActionButton(stringResource(if(playing) R.string.deck_media_pause else R.string.deck_play),if(playing) Icons.Outlined.Pause else Icons.Outlined.PlayArrow,
                { model.media("toggle",id) },SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = !model.busy)
            SenkoActionButton(stringResource(R.string.deck_media_stop),Icons.Outlined.Stop,{ model.media("stop",id) },SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = !model.busy)
        }
        val duration = status?.optDouble("durationMs")?.toFloat() ?: 0f
        if(duration > 0) {
            // The clip's seek bar sits in the panel on paper: the clip's name is the heading above, so the Style slider's bare
            // form (TalkBack still reads the name and position), the position under it; the seek still lands when the drag ends.
            val position = stringResource(R.string.deck_media_position,(status?.optDouble("positionMs") ?: 0.0).toInt()/1000,duration.toInt()/1000)
            SenkoSliderRow(item.optString("name"),seeks[id] ?: (status?.optDouble("positionMs")?.toFloat() ?: 0f),{ seeks[id] = it },0f..duration,
                position,onValueChangeFinished = { val value = seeks.remove(id); if(value != null) model.media("seek",id,value.toDouble()) },showsLabel = false)
            Text(position,style = SenkoType.footnote)
        }
        status?.optString("error")?.takeIf { it.isNotEmpty() && it != "null" }?.let { Text(it,color = MaterialTheme.colorScheme.error,style = SenkoType.body) }
    }
}
