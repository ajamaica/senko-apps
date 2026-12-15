package com.usesenko.app.decks

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Accessibility
import androidx.compose.material.icons.outlined.Animation
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.automirrored.outlined.Comment
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Replay
import androidx.compose.material.icons.outlined.Spellcheck
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoSpace

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import org.json.JSONArray
import org.json.JSONObject

@Composable
fun DeckReview(model: DeckModel) {
    Text(stringResource(R.string.deck_review_title),style = MaterialTheme.typography.titleMedium)
    listOf(R.string.deck_review_comments to "comment.list",R.string.deck_review_accessibility to "review.accessibility",
        R.string.deck_review_spelling to "review.spelling",R.string.deck_review_animation_order to "animation.get")
        .forEach { (label,id) ->
            val icon = when(id) { "comment.list" -> Icons.AutoMirrored.Outlined.Comment; "review.accessibility" -> Icons.Outlined.Accessibility; "review.spelling" -> Icons.Outlined.Spellcheck; else -> Icons.Outlined.Animation }
            SenkoActionButton(stringResource(label),icon,{ model.review(id) },SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = !model.busy)
        }
    if(model.reviewKind.isNotEmpty() && model.reviewResult.length() == 0) Text(stringResource(R.string.deck_review_no_results))
    model.reviewResult.objects().forEachIndexed { index,item ->
        when(model.reviewKind) {
            "comment.list" -> {
                Text(item.optString("author"),style = MaterialTheme.typography.labelMedium)
                Text(item.optString("text"))
                item.optJSONArray("replies").objects().forEach { Text(it.optString("text"),style = MaterialTheme.typography.bodySmall) }
                Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    val resolved = item.optBoolean("resolved")
                    SenkoActionButton(stringResource(if(resolved) R.string.deck_review_reopen else R.string.deck_review_resolve),if(resolved) Icons.Outlined.Replay else Icons.Outlined.Check,
                        { model.command("comment.resolve",JSONObject().put("index",index).put("resolved",!resolved)) },SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = !model.busy)
                    SenkoActionButton(stringResource(R.string.office_delete),Icons.Outlined.Delete,{ model.command("comment.delete",JSONObject().put("index",index)) },
                        SenkoActionKind.Destructive,SenkoActionSize.Compact,enabled = !model.busy)
                }
            }
            "animation.get" -> { Text("${index+1}. ${item.optString("effect")}"); Text(stringResource(R.string.deck_review_timing,item.optString("start"),item.optInt("durationMs")),style = MaterialTheme.typography.bodySmall) }
            else -> {
                Text(item.optString("issue").ifBlank { item.optString("word") })
                SenkoActionButton(stringResource(R.string.deck_review_go_to_slide,item.optInt("slide")+1),Icons.AutoMirrored.Outlined.ArrowForward,{
                    val ops = JSONArray().put(JSONObject().put("id","slide.go").put("params",JSONObject().put("index",item.optInt("slide"))))
                    if(item.has("shape")) ops.put(JSONObject().put("id","edit.select").put("params",JSONObject().put("ids",JSONArray().put(item.get("shape")))))
                    model.batch(ops)
                },SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = !model.busy)
            }
        }
        HorizontalDivider()
    }
}
