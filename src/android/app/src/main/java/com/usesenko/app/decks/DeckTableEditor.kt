package com.usesenko.app.decks

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CallMerge
import androidx.compose.material.icons.outlined.CallSplit
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.East
import androidx.compose.material.icons.outlined.North
import androidx.compose.material.icons.outlined.SelectAll
import androidx.compose.material.icons.outlined.South
import androidx.compose.material.icons.outlined.West
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import org.json.JSONArray
import org.json.JSONObject
@Composable internal fun DeckTableEditor(model: DeckModel) {
    var range by remember { mutableStateOf(false) }; var anchor by remember { mutableStateOf(0 to 0) }; var end by remember { mutableStateOf(0 to 0) }
    var choosingEnd by remember { mutableStateOf(false) }
    fun from() = JSONArray(listOf(anchor.first,anchor.second))
    fun to() = JSONArray(listOf(end.first,end.second))
    fun run(id: String,params: JSONObject) { model.command(id,params,model.tableData.optLong("revision")) }
    LaunchedEffect(model.state.optLong("revision")) { model.refreshTable() }
    DeckDialog(onDismissRequest = { model.tableEditing=false },properties=DialogProperties(usePlatformDefaultWidth=false)) {
        Surface(Modifier.fillMaxSize()) { Column(Modifier.fillMaxSize().safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth()) { Text(stringResource(R.string.deck_table_title),Modifier.weight(1f).padding(16.dp),style=MaterialTheme.typography.titleLarge); SenkoActionButton(stringResource(R.string.office_done),Icons.Outlined.Check,{model.tableEditing=false},SenkoActionKind.Primary,SenkoActionSize.Compact,modifier=Modifier.padding(end=SenkoSpace.s8)) }
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(SenkoSpace.s12),horizontalArrangement=Arrangement.spacedBy(SenkoSpace.s8),verticalAlignment=androidx.compose.ui.Alignment.CenterVertically) {
                SenkoChip(stringResource(R.string.deck_table_select_range),Icons.Outlined.SelectAll,range,{range=!range;choosingEnd=false})
                SenkoActionButton(stringResource(R.string.deck_tool_merge_short),Icons.Outlined.CallMerge,{run("table.merge",JSONObject().put("from",from()).put("to",to()))},SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled=range && !model.busy)
                SenkoActionButton(stringResource(R.string.deck_tool_split_short),Icons.Outlined.CallSplit,{run("table.split",JSONObject().put("cell",from()))},SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled=!model.busy)
                // direction: absolute (a column inserted left or right is the table's physical side, as its labels say)
                listOf(Triple(R.string.deck_table_insert_row_above,"table.insertRowAbove",Icons.Outlined.North),Triple(R.string.deck_table_insert_row_below,"table.insertRowBelow",Icons.Outlined.South),
                    Triple(R.string.deck_table_insert_column_left,"table.insertColumnLeft",Icons.Outlined.West),Triple(R.string.deck_table_insert_column_right,"table.insertColumnRight",Icons.Outlined.East),
                    Triple(R.string.deck_table_delete_row,"table.deleteRow",Icons.Outlined.Delete),Triple(R.string.deck_table_delete_column,"table.deleteColumn",Icons.Outlined.Delete)).forEach { (label,id,icon) ->
                    SenkoActionButton(stringResource(label),icon,{run(id,JSONObject().put(if(id.contains("Row")) "row" else "col",if(id.contains("Row")) anchor.first else anchor.second))},SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled=!model.busy)
                }
            }
            Text(stringResource(if(range) R.string.deck_table_hint_range else R.string.deck_table_hint_cell),Modifier.padding(12.dp),style=MaterialTheme.typography.bodySmall)
            val horizontal=rememberScrollState(); val rows=model.tableData.optJSONArray("rows").objects()
            LazyColumn(Modifier.weight(1f)) { items(rows.size) { row -> Row(Modifier.horizontalScroll(horizontal)) {
                Text("${row+1}",Modifier.width(36.dp).height(52.dp))
                rows[row].optJSONArray("cells").objects().forEachIndexed { column,cell ->
                    val selected=row in minOf(anchor.first,end.first)..maxOf(anchor.first,end.first) && column in minOf(anchor.second,end.second)..maxOf(anchor.second,end.second)
                    // style: exception (Document and canvas content: a table cell, its text and its selection, as the grid shows them)
                    TextButton(onClick={
                        if(range) { if(choosingEnd) end=row to column else {anchor=row to column;end=anchor};choosingEnd=!choosingEnd;run("table.selectCells",JSONObject().put("from",from()).put("to",to())) }
                        else {anchor=row to column;end=anchor;model.beginText(JSONObject().put("id",model.tableData.optLong("id")).put("cell",JSONArray(listOf(row,column))))}
                    },enabled=!model.busy && !cell.optBoolean("covered"),modifier=Modifier.width(110.dp).height(52.dp).background(if(selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surface)) { Text(if(cell.optBoolean("covered")) stringResource(R.string.deck_table_merged) else cell.optString("text").ifEmpty {stringResource(R.string.deck_table_empty)},maxLines=2) }
                }
            } } }
            model.error?.let {Text(slidesMessage(it),Modifier.padding(12.dp),color=MaterialTheme.colorScheme.error)}
        } }
    }
}
