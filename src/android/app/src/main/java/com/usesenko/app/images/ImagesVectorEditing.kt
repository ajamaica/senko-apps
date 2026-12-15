package com.usesenko.app.images

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.*

data class VectorPoint(val x:Double,val y:Double) {
    fun distance(p:VectorPoint)=hypot(x-p.x,y-p.y)
    fun json()=JSONArray().put(x).put(y)
    companion object { fun from(a:JSONArray)=VectorPoint(a.optDouble(0,0.0),a.optDouble(1,0.0)) }
}
data class VectorHit(val subpath:Int,val knot:Int,val handle:String="anchor")
data class ImageVectorPath(val name:String,val label:String,val kind:String,val layer:Long?,val geometry:JSONObject) {
    fun target()=JSONObject().put("name",name).also { if(layer!=null)it.put("layer",layer) }
    fun contours()=geometry.optJSONArray("subpaths")?.objects().orEmpty()
    fun knots(s:Int)=contours().getOrNull(s)?.optJSONArray("knots")?.objects().orEmpty()
    fun hit(point:VectorPoint,radius:Double,selected:VectorHit?):VectorHit? {
        var closest:Pair<Double,VectorHit>?=null
        contours().forEachIndexed { s,_ -> knots(s).forEachIndexed { k,knot ->
            val handles=if(selected?.subpath==s&&selected.knot==k)listOf("anchor","in","out")else listOf("anchor")
            handles.forEach { handle -> knot.optJSONArray(handle)?.let {
                val distance=VectorPoint.from(it).distance(point)
                if(distance<=radius&&distance<(closest?.first?:Double.POSITIVE_INFINITY))closest=distance to VectorHit(s,k,handle)
            } }
        } }
        return closest?.second
    }
    companion object {
        fun work()=ImageVectorPath("work","Work Path","work",null,JSONObject().put("subpaths",JSONArray()).put("fillRule","nonzero").put("inverted",false))
        fun from(o:JSONObject)=ImageVectorPath(o.getString("name"),o.getString("label"),o.getString("kind"),if(o.isNull("layer"))null else o.getLong("layer"),o.getJSONObject("path"))
    }
}
data class ImageTransformTarget(val key:String,val label:String,val kind:String,val layer:Long?,val index:Int?,val bounds:List<Double>) {
    val x0 get()=bounds[0];val y0 get()=bounds[1];val x1 get()=bounds[2];val y1 get()=bounds[3]
    val center get()=VectorPoint((x0+x1)/2,(y0+y1)/2)
    val corners get()=listOf(VectorPoint(x0,y0),VectorPoint(x1,y0),VectorPoint(x1,y1),VectorPoint(x0,y1))
    fun target()=JSONObject().put("target",if(index!=null)JSONObject().put("channel",index)else kind).also {if(layer!=null)it.put("layer",layer)}
    /** The target's box (document pixels, unrotated). */
    val rect get()=ImagesRect(x0,y0,x1-x0,y1-y0)
    companion object {
        fun from(o:JSONObject):ImageTransformTarget {
            val b=o.getJSONArray("bounds");require(b.length()==4)
            return ImageTransformTarget(o.getString("key"),o.getString("label"),o.getString("kind"),if(o.isNull("layer"))null else o.getLong("layer"),if(o.isNull("index"))null else o.getInt("index"),(0..3).map(b::getDouble))
        }
        fun matrix(dx:Double,dy:Double,sx:Double,sy:Double,angle:Double,pivot:VectorPoint):List<Double> {
            val r=angle*PI/180;val a=cos(r)*sx;val b=sin(r)*sx;val c=-sin(r)*sy;val d=cos(r)*sy
            return listOf(a,b,c,d,pivot.x+dx-a*pivot.x-c*pivot.y,pivot.y+dy-b*pivot.x-d*pivot.y)
        }
        fun apply(m:List<Double>,p:VectorPoint)=VectorPoint(m[0]*p.x+m[2]*p.y+m[4],m[1]*p.x+m[3]*p.y+m[5])
    }
}
fun JSONArray.objects():List<JSONObject> = (0 until length()).mapNotNull(::optJSONObject)
fun ImagesState.paths()=document?.optJSONArray("vectorPaths")?.objects()?.mapNotNull {runCatching {ImageVectorPath.from(it)}.getOrNull()}.orEmpty()
fun ImagesState.path()=paths().firstOrNull {it.name==pathName}?:ImageVectorPath.work()
fun ImagesState.transformTargets()=document?.optJSONArray("transformTargets")?.objects()?.mapNotNull {runCatching {ImageTransformTarget.from(it)}.getOrNull()}.orEmpty()
fun ImagesState.transformTarget()=transformTargets().firstOrNull {it.key==transformKey}?:transformTargets().firstOrNull()
private fun flatten(a:JSONArray?):List<JSONObject> = a?.objects()?.flatMap {listOf(it)+flatten(it.optJSONArray("children"))}.orEmpty()
fun ImagesState.activeLayer():JSONObject? =
    flatten(document?.optJSONArray("layers")).firstOrNull {it.optLong("id")==document?.optLong("activeLayer")}

/**
 * One visible leaf layer's content bounds (inspect `layerBounds`, top-most first). [locked]: `edit.transform` refuses it
 * (its own or a group's lock; never the Background's, which a transform converts); [background]: Photoshop's locked
 * Background, which Auto-Select never picks. iOS twin: ImagesDocument.LayerBound.
 */
data class ImagesLayerBound(val id:Long,val rect:ImagesRect,val locked:Boolean,val background:Boolean) {
    val pickable get()=!locked&&!background
}
fun ImagesState.layerBounds():List<ImagesLayerBound> = document?.optJSONArray("layerBounds")?.objects()?.mapNotNull {o->
    val b=o.optJSONArray("bounds")?.takeIf {it.length()==4}?:return@mapNotNull null
    ImagesLayerBound(o.optLong("id"),ImagesRect(b.getDouble(0),b.getDouble(1),b.getDouble(2)-b.getDouble(0),b.getDouble(3)-b.getDouble(1)),
        o.optBoolean("locked"),o.optBoolean("background"))
}.orEmpty()
/** The top-most layer Auto-Select may pick whose bounds hold ([x], [y]) (the canvas's guess while a drag picks). */
fun ImagesState.pickableAt(x:Double,y:Double)=layerBounds().firstOrNull {it.pickable&&it.rect.contains(x,y)}

/**
 * Move's pending free transform (Photoshop's): a raster target scaled or rotated on the canvas, shown as a staged preview
 * re-rendered from the original pixels until ✓ commits it as one `edit.transform` or ✕ drops it. [original] is the
 * target's box when it opened; [rect] and [angle] (degrees clockwise) are where the box is now. iOS twin: ImagesPendingTransform.
 */
data class ImagesPendingTransform(val target:ImageTransformTarget,val rect:ImagesRect,val angle:Double,val original:ImagesRect) {
    val matrix get()=ImagesCanvasGeometry.matrix(original,rect,angle)
}
/** The context bar's one-step transforms about the target's centre. */
enum class ImagesMoveAction { FLIP_HORIZONTAL, FLIP_VERTICAL, ROTATE_90 }

/** Move's target is the pixels of a layer `edit.transform` refuses: no handles, no transforms. */
fun ImagesState.moveLocked():Boolean {
    val target=transformTarget()?:return false
    if(target.kind!="pixels"||target.layer==null)return false
    return layerBounds().firstOrNull {it.id==target.layer}?.locked==true
}
/** Move can transform its target: a layer is selected and it isn't locked. */
fun ImagesState.canTransform()=activeLayer()!=null&&transformTarget()!=null&&!moveLocked()
/** Whether Move draws its box and handles (not after a tap on no layer, never on a locked layer). */
fun ImagesState.moveHandlesShown()=canTransform()&&!moveHandlesHidden
/** Whether transforming [target] resamples pixels (a Pixel layer, a mask, an alpha channel, the Quick Mask): those scale and
 * rotate as a pending transform; Smart Objects, type and shapes transform losslessly and commit at once. */
fun ImagesState.resamples(target:ImageTransformTarget):Boolean {
    if(target.kind!="pixels")return true
    return flatten(document?.optJSONArray("layers")).firstOrNull {it.optLong("id")==target.layer}?.optString("kind")=="Pixel"
}
/** The box [target] is shown in: the pending transform's while one is open for it, else its bounds unrotated. */
fun ImagesState.moveBox(target:ImageTransformTarget):Pair<ImagesRect,Double> =
    pending?.takeIf {it.target.key==target.key}?.let {it.rect to it.angle}?:(target.rect to 0.0)
