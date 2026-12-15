package com.usesenko.app.decks
import android.app.Presentation
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.*
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import com.usesenko.app.ui.theme.SenkoTheme

/** A platform presentation window follows the shared audience frame; private notes stay here. */
internal class DeckExternalDisplay(private val activity: ComponentActivity,private val model: DeckModel): DisplayManager.DisplayListener {
    private val manager=activity.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
    private val windows=mutableMapOf<Int,Presentation>()
    private var started=false
    fun start() {if(started) return;started=true;manager.registerDisplayListener(this,Handler(Looper.getMainLooper()));refresh()}
    fun stop() {started=false;manager.unregisterDisplayListener(this);windows.values.forEach {it.dismiss()};windows.clear()}
    private fun refresh() {
        val displays=manager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
        val available=displays.map {it.displayId}.toSet()
        windows.keys.toList().filter {it !in available}.forEach {windows.remove(it)?.dismiss()}
        for(display in displays) if(display.displayId !in windows) {
            val window=object:Presentation(activity,display) {
                override fun onCreate(state: Bundle?) {
                    super.onCreate(state)
                    val view=ComposeView(context)
                    view.setViewTreeLifecycleOwner(activity);view.setViewTreeSavedStateRegistryOwner(activity)
                    view.setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnDetachedFromWindow)
                    view.setContent {SenkoTheme {DeckAudience(model)}}
                    setContentView(view)
                }
            }
            try {window.show();windows[display.displayId]=window} catch(e: android.view.WindowManager.InvalidDisplayException) {model.error="The presentation display disconnected."}
        }
    }
    override fun onDisplayAdded(id: Int) {if(started) refresh()}
    override fun onDisplayRemoved(id: Int) {windows.remove(id)?.dismiss()}
    override fun onDisplayChanged(id: Int) {if(started) refresh()}
}
@Composable private fun DeckAudience(model: DeckModel) {
    val bytes=model.showPreview
    val image=remember(bytes) {bytes?.let {android.graphics.BitmapFactory.decodeByteArray(it,0,it.size)?.asImageBitmap()}}
    val density=LocalDensity.current; val ink=MaterialTheme.colorScheme.primary
    // style: exception (Camera and media overlays: the audience screen, the slide shown on black)
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black),contentAlignment=Alignment.Center) {
        if(image!=null) {
            val width=minOf(maxWidth,maxHeight*(image.width.toFloat()/image.height)); val height=width*(image.height.toFloat()/image.width)
            val slideWidth=model.showState.optJSONArray("slideSize")?.optDouble(0,960.0) ?: 960.0
            val factor=with(density) {width.toPx()}/slideWidth
            Box(Modifier.size(width,height)) {
                Image(image,stringResource(R.string.deck_show_slide,model.showState.optInt("slide")+1),Modifier.fillMaxSize())
                Canvas(Modifier.fillMaxSize()) {
                    if(model.showState.isNull("blank")) {
                        val paths=model.showState.optJSONArray("ink")
                        for(i in 0 until (paths?.length() ?: 0)) {val points=paths!!.getJSONArray(i);val path=Path();for(j in 0 until points.length()) {val p=points.getJSONArray(j);val x=(p.optDouble(0)*factor).toFloat();val y=(p.optDouble(1)*factor).toFloat();if(j==0) path.moveTo(x,y) else path.lineTo(x,y)};drawPath(path,ink,style=Stroke(maxOf(2f,(2.5*factor).toFloat())))}
                    }
                }
            }
        }
    }
}
