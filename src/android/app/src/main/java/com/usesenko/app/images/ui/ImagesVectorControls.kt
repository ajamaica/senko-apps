package com.usesenko.app.images.ui

import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoChoiceRow
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.usesenko.app.images.*
import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoMenuItem

@Composable
fun ImagesPathControls(state:ImagesState,model:ImagesModel) {
    // The other children keep their spacing; 8 dp only after the hint and between outlined actions (which must not touch).
    val gap=Modifier.padding(top=SenkoSpace.s8)
    val path=state.path()
    Text(stringResource(R.string.images_path_hint),Modifier.padding(bottom=SenkoSpace.s8),style=MaterialTheme.typography.bodySmall)
    VectorChoice(stringResource(R.string.images_path),path.label,(listOf(ImageVectorPath.work())+state.paths()).distinctBy {it.name}.map {it.name to it.label},!state.busy) {model.pathName(it)}
    ImagesTextAction(stringResource(R.string.images_path_new_work),Icons.Outlined.Add,{model.pathName("work");model.replacePath(ImageVectorPath.work())},enabled=!state.busy,modifier=gap)
    ImagesTextAction(stringResource(R.string.images_path_add_center),Icons.Outlined.MyLocation,{
        val point=VectorPoint((state.preview?.width?:0)/2.0,(state.preview?.height?:0)/2.0)
        model.pathGesture(point,point,path,null,state.identity)
    },enabled=!state.busy,modifier=gap)
    if(path.contours().isEmpty())return
    ImagesTextAction(stringResource(if(path.contours().last().getBoolean("closed"))R.string.images_path_open else R.string.images_path_close),Icons.Outlined.Timeline,{
        val geometry=JSONObject(path.geometry.toString());val last=geometry.getJSONArray("subpaths").getJSONObject(path.contours().size-1)
        last.put("closed",!last.getBoolean("closed"));model.replacePath(path.copy(geometry=geometry))
    },enabled=!state.busy,modifier=gap)
    val anchors=path.contours().flatMapIndexed {s,_ ->path.knots(s).indices.map {VectorHit(s,it)}}
    LazyColumn(Modifier.fillMaxWidth().height(192.dp)) {
        items(anchors,key={"${it.subpath}:${it.knot}"}) {hit ->
            // A list row that acts at once (select this anchor): the choice row's action form.
            SenkoChoiceRow(stringResource(R.string.images_contour_anchor,hit.subpath+1,hit.knot+1),{model.pathAnchor(hit)},icon=Icons.Outlined.RadioButtonUnchecked,enabled=!state.busy)
        }
    }
    state.pathAnchor?.let {hit -> path.knots(hit.subpath).getOrNull(hit.knot)?.let {knot ->
        key(path.name,hit,state.pathGeneration) {PathAnchorControls(state,model,path,hit,VectorPoint.from(knot.getJSONArray("anchor")))}
    } }
    var name by remember(path.name) {mutableStateOf("")}
    SenkoField(stringResource(R.string.images_path_saved_name),name,{name=it.take(120)},modifier=Modifier.fillMaxWidth())
    ImagesTextAction(stringResource(R.string.images_path_save),Icons.Outlined.Save,{model.savePath(name,path)},enabled=!state.busy&&name.isNotBlank())
    fun run(id:String,extra:JSONObject=JSONObject()) {
        val params=path.target();extra.keys().forEach {params.put(it,extra.get(it))};model.run(id,params)
    }
    ImagesTextAction(stringResource(R.string.images_path_selection),Icons.Outlined.HighlightAlt,{run("path.toSelection")},enabled=!state.busy,modifier=gap)
    ImagesTextAction(stringResource(R.string.images_path_fill),Icons.Outlined.FormatColorFill,{run("path.fill",JSONObject().put("color",model.brushColor))},enabled=!state.busy,modifier=gap)
    ImagesTextAction(stringResource(R.string.images_path_stroke),Icons.Outlined.Gesture,{run("path.stroke",JSONObject().put("color",model.brushColor).put("size",model.brushSize.toDouble()).put("hardness",model.brushHardness.toDouble()).put("opacity",model.brushOpacity*100.0))},enabled=!state.busy,modifier=gap)
    ImagesTextAction(stringResource(R.string.images_path_shape),Icons.Outlined.Category,{model.run("shape.create",JSONObject().put("kind","path").put("path",JSONObject(path.geometry.toString())).put("fill",model.brushColor))},enabled=!state.busy,modifier=gap)
}

@Composable
private fun PathAnchorControls(state:ImagesState,model:ImagesModel,path:ImageVectorPath,hit:VectorHit,point:VectorPoint) {
    val version=remember {state.identity}
    var x by remember {mutableStateOf(point.x.toString())};var y by remember {mutableStateOf(point.y.toString())}
    val finiteMessage=stringResource(R.string.images_error_finite_coordinates)
    if(version!=state.identity)Text(stringResource(R.string.images_anchor_stale),style=MaterialTheme.typography.bodySmall)
    Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
        SenkoField(stringResource(R.string.images_anchor_x),x,{x=it},modifier=Modifier.weight(1f))
        SenkoField(stringResource(R.string.images_anchor_y),y,{y=it},modifier=Modifier.weight(1f))
    }
    ImagesTextAction(stringResource(R.string.images_path_move_anchor),Icons.Outlined.OpenWith,{
        val nx=x.toDoubleOrNull();val ny=y.toDoubleOrNull()
        if(nx==null||ny==null||!nx.isFinite()||!ny.isFinite())model.error(finiteMessage)
        else model.run("path.moveAnchors",path.target().put("anchors",JSONArray().put(JSONArray().put(hit.subpath).put(hit.knot))).put("move",JSONArray().put(nx-point.x).put(ny-point.y)),draft=version,refreshPath=true)
    },enabled=!state.busy&&version==state.identity)
    fun edit(id:String,smooth:Boolean=false) {
        val params=path.target().put("subpath",hit.subpath).put("knot",hit.knot)
        if(smooth)params.put("out",VectorPoint(point.x+24,point.y).json())
        model.run(id,params,draft=version,refreshPath=true)
    }
    Row {
        ImagesTextAction(stringResource(R.string.images_path_corner),Icons.Outlined.Crop,{edit("path.convertPoint")},enabled=!state.busy&&version==state.identity)
        ImagesTextAction(stringResource(R.string.images_path_smooth),Icons.Outlined.Gesture,{edit("path.convertPoint",true)},enabled=!state.busy&&version==state.identity)
    }
    ImagesTextAction(stringResource(R.string.images_path_insert_anchor),Icons.Outlined.AddCircleOutline,{edit("path.addAnchor")},enabled=!state.busy&&version==state.identity)
    ImagesTextAction(stringResource(R.string.images_path_delete_anchor),Icons.Outlined.Delete,{edit("path.deleteAnchor")},enabled=!state.busy&&version==state.identity)
}

@Composable
private fun VectorChoice(label:String,value:String,choices:List<Pair<String,String>>,enabled:Boolean,onChoose:(String)->Unit) {
    SenkoMenuButton("$label · $value",Icons.Outlined.ArrowDropDown,enabled) {close ->
        choices.forEach {(key,title)->
            SenkoMenuItem(
                title,
                onClick = {close();onChoose(key)},
                selected = title == value,
            )
        }
    }
}

@Composable
fun ImagesTextControls(state:ImagesState,model:ImagesModel) {
    val opening=remember {state.identity}
    val layer=remember {state.activeLayer()?.takeIf {it.has("text")}}
    val saved=layer?.optJSONObject("text")
    var text by remember {mutableStateOf(saved?.optString("text").orEmpty())}
    // New text follows the image: 48 pt is a hairline on a phone photo.
    val docWidth=state.document?.optInt("width")?:0
    val docHeight=state.document?.optInt("height")?:0
    val resolution=state.document?.optDouble("resolution")?.takeIf {!it.isNaN()}
    val startSize=remember {ImagesStartSizes.textSize(docWidth,docHeight,resolution)}
    var size by remember {mutableFloatStateOf(saved?.optDouble("sizePt",startSize)?.toFloat()?:startSize.toFloat())}
    val originalColor=remember {
        saved?.optJSONArray("colorRGBA")?.takeIf {it.length()==4}?.let {a->"#"+(0..3).joinToString("") {i->"%02x".format(a.getInt(i))}}?:model.brushColor
    }
    var color by remember {mutableStateOf(ImagesHex.parse(originalColor))}
    Text(stringResource(if(layer==null)R.string.images_text_add else R.string.images_text_edit),style=MaterialTheme.typography.labelLarge)
    if(opening!=state.identity)Text(stringResource(R.string.images_text_stale),style=MaterialTheme.typography.bodySmall)
    SenkoField(stringResource(R.string.images_text_field),text,{text=it},singleLine=false,modifier=Modifier.fillMaxWidth())
    ImagesColorRow(color,allowsAlpha=true,sampling=model.sampling?.id=="text",
        onSampling={on->model.sampling=if(on)ImagesSampling("text") {color=it} else null}) {color=it}
    val sizeMax=remember {maxOf(ImagesStartSizes.textSizeLimit(docWidth,docHeight,resolution).toFloat(),size)}
    ImagesSliderRow(stringResource(R.string.images_text_size),size,0.5f..sizeMax,"${size.toInt()} pt") {size=it}
    ImagesPrimaryAction(stringResource(R.string.images_apply),Icons.Outlined.Check,onClick={
        val hex=ImagesHex.format(color,alpha=true)
        val params=JSONObject().put("text",text).put("size",size.toDouble())
        if(layer!=null)params.put("layer",layer.getLong("id"))
        else {
            // New text starts centred on the image, where it is seen and Move can take it.
            val anchor=ImagesStartSizes.textAnchor(docWidth,docHeight,size.toDouble(),resolution)
            params.put("x",anchor.first).put("y",anchor.second).put("align","center")
        }
        if(layer==null||!hex.equals(originalColor,ignoreCase=true))params.put("color",hex)
        model.run(if(layer==null)"type.create"else"type.edit",params,draft=opening)
    },enabled=!state.busy&&opening==state.identity&&text.isNotEmpty())
}
