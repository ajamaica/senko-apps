package com.usesenko.app.images.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import com.usesenko.app.images.*

/** The Paths tool's contours, anchors and the selected anchor's handles (Move draws its own box: ImagesCanvasOverlay). */
fun DrawScope.drawEditingOverlay(state:ImagesState,scale:Float,left:Float,top:Float,color:Color) {
    fun screen(p:VectorPoint)=Offset(left+p.x.toFloat()*scale,top+p.y.toFloat()*scale)
    fun anchor(p:Offset)=drawRect(color,topLeft=p-Offset(6.dp.toPx(),6.dp.toPx()),size=Size(12.dp.toPx(),12.dp.toPx()))
    if(state.inspector==ImagesTools.Inspector.PATHS) {
        val path=state.path()
        path.contours().forEachIndexed {s,contour ->
            val knots=path.knots(s);val line=Path()
            knots.firstOrNull()?.let {k->screen(VectorPoint.from(k.getJSONArray("anchor"))).let {line.moveTo(it.x,it.y)}}
            val pairs=knots.zipWithNext().toMutableList()
            if(contour.getBoolean("closed")&&knots.isNotEmpty())pairs+=knots.last() to knots.first()
            pairs.forEach {(a,b)->
                val p=screen(VectorPoint.from(b.getJSONArray("anchor")));val c1=screen(VectorPoint.from(a.getJSONArray("out")));val c2=screen(VectorPoint.from(b.getJSONArray("in")))
                line.cubicTo(c1.x,c1.y,c2.x,c2.y,p.x,p.y)
            }
            // style: exception (Document and canvas content: the path's white halo under its stroke, drawn over the image)
            drawPath(line,Color.White,style=Stroke(4.dp.toPx()));drawPath(line,color,style=Stroke(2.dp.toPx()))
            knots.forEachIndexed {k,knot ->
                val a=screen(VectorPoint.from(knot.getJSONArray("anchor")))
                if(state.pathAnchor?.subpath==s&&state.pathAnchor.knot==k)for(h in listOf("in","out")) {
                    val p=screen(VectorPoint.from(knot.getJSONArray(h)));drawLine(color,a,p,1.dp.toPx());drawCircle(color,5.dp.toPx(),p)
                }
                anchor(a)
            }
        }
    }
}
