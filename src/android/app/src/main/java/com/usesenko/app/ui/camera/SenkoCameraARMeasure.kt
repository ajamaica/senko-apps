package com.usesenko.app.ui.camera

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Bitmap
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.opengl.Matrix
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.Coordinates2d
import com.google.ar.core.DepthPoint
import com.google.ar.core.Frame
import com.google.ar.core.Plane
import com.google.ar.core.Point
import com.google.ar.core.Session
import com.google.ar.core.TrackingFailureReason
import com.google.ar.core.TrackingState
import com.usesenko.app.R
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

internal enum class ArSupport { CHECKING, SUPPORTED, UNSUPPORTED }

/** What the renderer saw on its latest frame, already projected into view pixels. */
internal data class ArOverlayFrame(
    val width: Int = 0,
    val height: Int = 0,
    /** Reticle hit on a detected surface, snapped to nearby endpoints. */
    val hit: Vec3? = null,
    val hint: Int? = null,
    /** The ruler these projections belong to; null entries sit behind the camera. */
    val ruler: CameraARRuler = CameraARRuler(),
    val projected: List<List<Offset?>> = emptyList(),
    val liveMeters: Double? = null,
)

/** Live AR ruler state. The renderer owns the session; Compose only sees summarized values. */
internal class ArMeasureModel {
    var ruler by mutableStateOf(CameraARRuler())
    var frame by mutableStateOf(ArOverlayFrame()); private set
    /** Set when ARCore can't start, so the camera falls back to the photo ruler. */
    var failed by mutableStateOf(false)
    val surfaceFound get() = frame.hit != null
    @Volatile internal var snapshotRequest: CompletableDeferred<Bitmap?>? = null
    private val main = Handler(Looper.getMainLooper())

    fun liveReadout(metric: Boolean): String? {
        frame.liveMeters?.let { return CameraARRuler.format(it, metric) }
        val last = ruler.lines.lastOrNull { it.size > 1 } ?: return null
        return CameraARRuler.format(CameraARRuler.length(last), metric)
    }

    fun addPoint(): Boolean {
        val hit = frame.hit ?: return false
        ruler = ruler.add(hit)
        return true
    }

    fun finishLine() { ruler = ruler.finishLine() }
    fun undo() { ruler = ruler.undo() }
    fun reset() { ruler = ruler.reset() }

    internal fun publish(next: ArOverlayFrame) { main.post { frame = next } }

    /** Camera frame plus the drawn measurements, at view resolution. */
    suspend fun snapshot(metric: Boolean, density: Float): Bitmap? {
        val request = CompletableDeferred<Bitmap?>()
        snapshotRequest = request
        val frameBitmap = withTimeoutOrNull(3000) { request.await() } ?: return null
        val composed = frameBitmap.copy(Bitmap.Config.ARGB_8888, true)
        frameBitmap.recycle()
        drawArOverlay(android.graphics.Canvas(composed), frame, metric, density, reticle = false)
        return composed
    }
}

/** Resolves ARCore support once; a slow or failing check falls back to the photo ruler. */
@Composable
internal fun rememberArSupport(): ArSupport {
    val context = LocalContext.current
    var support by remember { mutableStateOf(ArSupport.CHECKING) }
    LaunchedEffect(Unit) {
        repeat(20) {
            val availability = try { ArCoreApk.getInstance().checkAvailability(context) } catch (_: Exception) { ArCoreApk.Availability.UNKNOWN_ERROR }
            if (!availability.isTransient) {
                support = if (availability.isSupported) ArSupport.SUPPORTED else ArSupport.UNSUPPORTED
                return@LaunchedEffect
            }
            delay(250)
        }
        support = ArSupport.UNSUPPORTED
    }
    return support
}

/** Hosts the AR camera; lines, labels, and the reticle are drawn as crisp 2D overlays. */
@Composable
internal fun ArMeasureView(model: ArMeasureModel, metric: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    val renderer = remember { ArRenderer(context, model) }
    val view = remember {
        GLSurfaceView(context).apply {
            preserveEGLContextOnPause = true
            setEGLContextClientVersion(2)
            setEGLConfigChooser(8, 8, 8, 8, 16, 0)
            setRenderer(renderer)
            renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
        }
    }
    DisposableEffect(lifecycle) {
        // World coordinates restart with every session, so old points can't carry over.
        model.reset()
        var session: Session? = null
        var installRequested = false
        var running = false
        fun resume() {
            if (running || model.failed) return
            try {
                if (session == null) {
                    val activity = context.findActivity() ?: throw IllegalStateException("No activity")
                    if (ArCoreApk.getInstance().requestInstall(activity, !installRequested) == ArCoreApk.InstallStatus.INSTALL_REQUESTED) {
                        installRequested = true
                        return
                    }
                    session = Session(context).also { it.configure(measureConfig(it)) }
                }
                session!!.resume()
                renderer.session = session
                view.onResume()
                running = true
            } catch (_: Exception) {
                // Declined install, unsupported device, or camera in use.
                model.failed = true
            }
        }
        fun pause() {
            if (!running) return
            view.onPause()
            session?.pause()
            running = false
        }
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> resume()
                Lifecycle.Event.ON_PAUSE -> pause()
                else -> Unit
            }
        }
        lifecycle.lifecycle.addObserver(observer)
        if (lifecycle.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) resume()
        onDispose {
            lifecycle.lifecycle.removeObserver(observer)
            pause()
            renderer.session = null
            session?.close()
            model.snapshotRequest?.complete(null)
        }
    }
    Box(modifier) {
        AndroidView(factory = { view }, modifier = Modifier.fillMaxSize())
        Canvas(Modifier.fillMaxSize()) {
            drawIntoCanvas { drawArOverlay(it.nativeCanvas, model.frame, metric, density, reticle = true) }
        }
    }
}

private fun measureConfig(session: Session) = Config(session).apply {
    planeFindingMode = Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL
    updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
    focusMode = Config.FocusMode.AUTO
    lightEstimationMode = Config.LightEstimationMode.DISABLED
    // Depth makes hits on edges and unfeatured surfaces far more reliable where supported.
    depthMode = if (session.isDepthModeSupported(Config.DepthMode.AUTOMATIC)) Config.DepthMode.AUTOMATIC else Config.DepthMode.DISABLED
}

internal fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}

/** Shared by the live overlay and the captured frame, so the photo matches what the user saw. */
internal fun drawArOverlay(canvas: android.graphics.Canvas, frame: ArOverlayFrame, metric: Boolean, density: Float, reticle: Boolean) {
    val white = android.graphics.Color.WHITE
    val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = white; strokeWidth = 3 * density; style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND
        setShadowLayer(2 * density, 0f, 0f, 0x66000000)
    }
    val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = white; style = Paint.Style.FILL; setShadowLayer(2 * density, 0f, 0f, 0x66000000) }
    val label = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.BLACK; textSize = 15 * density; typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD); textAlign = Paint.Align.CENTER }
    val pill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = white; style = Paint.Style.FILL }
    fun place(text: String, a: Offset, b: Offset) {
        val width = label.measureText(text) + 20 * density
        val x = (a.x + b.x) / 2; val y = (a.y + b.y) / 2 - 16 * density
        canvas.drawRoundRect(RectF(x - width / 2, y - 11 * density, x + width / 2, y + 11 * density), 11 * density, 11 * density, pill)
        canvas.drawText(text, x, y - (label.ascent() + label.descent()) / 2, label)
    }
    frame.ruler.lines.forEachIndexed { index, points ->
        val projected = frame.projected.getOrNull(index) ?: return@forEachIndexed
        projected.forEachIndexed { pointIndex, point ->
            point ?: return@forEachIndexed
            canvas.drawCircle(point.x, point.y, 5 * density, dot)
            val previous = projected.getOrNull(pointIndex - 1) ?: return@forEachIndexed
            canvas.drawLine(previous.x, previous.y, point.x, point.y, line)
            place(CameraARRuler.format(points[pointIndex - 1].distance(points[pointIndex]), metric), previous, point)
        }
    }
    val center = Offset(frame.width / 2f, frame.height / 2f)
    // The open line's last point, where the live segment to the reticle starts.
    val end = if (frame.ruler.isDrawing) frame.projected.lastOrNull()?.lastOrNull() else null
    if (end != null && frame.liveMeters != null) {
        val dashed = Paint(line).apply { pathEffect = DashPathEffect(floatArrayOf(8 * density, 6 * density), 0f) }
        canvas.drawLine(end.x, end.y, center.x, center.y, dashed)
        place(CameraARRuler.format(frame.liveMeters, metric), end, center)
    }
    if (reticle && frame.width > 0) {
        val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE; strokeWidth = 2.5f * density
            color = if (frame.hit != null) white else 0x80FFFFFF.toInt()
            if (frame.hit == null) pathEffect = DashPathEffect(floatArrayOf(4 * density, 4 * density), 0f)
            setShadowLayer(2 * density, 0f, 0f, 0x66000000)
        }
        canvas.drawCircle(center.x, center.y, (if (frame.hit == null) 18 else 12) * density, ring)
        canvas.drawCircle(center.x, center.y, 3 * density, Paint(ring).apply { pathEffect = null })
    }
}

/** Draws the camera image and projects the ruler every frame on the GL thread. */
private class ArRenderer(private val context: Context, private val model: ArMeasureModel) : GLSurfaceView.Renderer {
    @Volatile var session: Session? = null
    private var bound: Session? = null
    private var geometryDirty = true
    private var width = 0
    private var height = 0
    private var texture = 0
    private var program = 0
    private var positionAttribute = 0
    private var texCoordAttribute = 0
    private val quad = floatBuffer(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val texCoords = floatBuffer(FloatArray(8))
    private val view = FloatArray(16)
    private val projection = FloatArray(16)
    private val viewProjection = FloatArray(16)

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        val textures = IntArray(1)
        GLES20.glGenTextures(1, textures, 0)
        texture = textures[0]
        val target = GLES11Ext.GL_TEXTURE_EXTERNAL_OES
        GLES20.glBindTexture(target, texture)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        program = GLES20.glCreateProgram().also {
            GLES20.glAttachShader(it, shader(GLES20.GL_VERTEX_SHADER, VERTEX_SHADER))
            GLES20.glAttachShader(it, shader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT_SHADER))
            GLES20.glLinkProgram(it)
        }
        positionAttribute = GLES20.glGetAttribLocation(program, "a_Position")
        texCoordAttribute = GLES20.glGetAttribLocation(program, "a_TexCoord")
        bound = null
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        GLES20.glViewport(0, 0, width, height)
        this.width = width; this.height = height
        geometryDirty = true
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT or GLES20.GL_DEPTH_BUFFER_BIT)
        val session = session ?: return
        if (bound !== session) { session.setCameraTextureName(texture); bound = session; geometryDirty = true }
        if (geometryDirty) {
            session.setDisplayGeometry(ContextCompat.getDisplayOrDefault(context).rotation, width, height)
            geometryDirty = false
        }
        val frame = try { session.update() } catch (_: Exception) { return }
        if (frame.hasDisplayGeometryChanged()) {
            quad.position(0); texCoords.position(0)
            frame.transformCoordinates2d(Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES, quad, Coordinates2d.TEXTURE_NORMALIZED, texCoords)
        }
        if (frame.timestamp == 0L) return
        drawBackground()
        report(frame)
        model.snapshotRequest?.let { request ->
            model.snapshotRequest = null
            request.complete(runCatching { readPixels() }.getOrNull())
        }
    }

    private fun drawBackground() {
        GLES20.glDisable(GLES20.GL_DEPTH_TEST)
        GLES20.glDepthMask(false)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texture)
        GLES20.glUseProgram(program)
        quad.position(0); texCoords.position(0)
        GLES20.glVertexAttribPointer(positionAttribute, 2, GLES20.GL_FLOAT, false, 0, quad)
        GLES20.glVertexAttribPointer(texCoordAttribute, 2, GLES20.GL_FLOAT, false, 0, texCoords)
        GLES20.glEnableVertexAttribArray(positionAttribute)
        GLES20.glEnableVertexAttribArray(texCoordAttribute)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(positionAttribute)
        GLES20.glDisableVertexAttribArray(texCoordAttribute)
        GLES20.glDepthMask(true)
        GLES20.glEnable(GLES20.GL_DEPTH_TEST)
    }

    private fun report(frame: Frame) {
        val camera = frame.camera
        val tracking = camera.trackingState == TrackingState.TRACKING
        val hint = if (tracking) null else when (camera.trackingFailureReason) {
            TrackingFailureReason.EXCESSIVE_MOTION -> R.string.camera_ar_slow_down
            TrackingFailureReason.INSUFFICIENT_FEATURES, TrackingFailureReason.INSUFFICIENT_LIGHT -> R.string.camera_ar_more_detail
            else -> R.string.camera_ar_find_surfaces
        }
        val ruler = model.ruler
        val hit = if (tracking) hitCenter(frame)?.let(ruler::snapped) else null
        camera.getProjectionMatrix(projection, 0, 0.01f, 100f)
        camera.getViewMatrix(view, 0)
        Matrix.multiplyMM(viewProjection, 0, projection, 0, view, 0)
        val projected = ruler.lines.map { line -> line.map(::project) }
        val live = ruler.activeEnd?.let { end -> hit?.let(end::distance) }
        model.publish(ArOverlayFrame(width, height, hit, hint, ruler, projected, live))
    }

    /** Planes first, then depth and oriented feature points, like the Measure app's reticle. */
    private fun hitCenter(frame: Frame): Vec3? {
        for (hit in frame.hitTest(width / 2f, height / 2f)) {
            val trackable = hit.trackable
            val usable = when (trackable) {
                is Plane -> trackable.trackingState == TrackingState.TRACKING && trackable.isPoseInPolygon(hit.hitPose)
                is DepthPoint -> true
                is Point -> trackable.orientationMode == Point.OrientationMode.ESTIMATED_SURFACE_NORMAL
                else -> false
            }
            if (usable) return hit.hitPose.let { Vec3(it.tx(), it.ty(), it.tz()) }
        }
        return null
    }

    private fun project(point: Vec3): Offset? {
        val out = FloatArray(4)
        Matrix.multiplyMV(out, 0, viewProjection, 0, floatArrayOf(point.x, point.y, point.z, 1f), 0)
        if (out[3] <= 0f) return null
        return Offset((out[0] / out[3] + 1) / 2 * width, (1 - out[1] / out[3]) / 2 * height)
    }

    private fun readPixels(): Bitmap {
        val buffer = ByteBuffer.allocateDirect(width * height * 4).order(ByteOrder.nativeOrder())
        GLES20.glReadPixels(0, 0, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buffer)
        buffer.rewind()
        val flipped = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { copyPixelsFromBuffer(buffer) }
        // GL rows start at the bottom.
        val upright = Bitmap.createBitmap(flipped, 0, 0, width, height, android.graphics.Matrix().apply { preScale(1f, -1f) }, false)
        if (upright !== flipped) flipped.recycle()
        return upright
    }

    private fun shader(type: Int, source: String) = GLES20.glCreateShader(type).also {
        GLES20.glShaderSource(it, source)
        GLES20.glCompileShader(it)
    }

    private fun floatBuffer(values: FloatArray): FloatBuffer =
        ByteBuffer.allocateDirect(values.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(values); position(0) }

    private companion object {
        const val VERTEX_SHADER = """
            attribute vec4 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            void main() { gl_Position = a_Position; v_TexCoord = a_TexCoord; }
        """
        const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 v_TexCoord;
            uniform samplerExternalOES s_Texture;
            void main() { gl_FragColor = texture2D(s_Texture, v_TexCoord); }
        """
    }
}
