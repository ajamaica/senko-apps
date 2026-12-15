package com.usesenko.app.service

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Point
import android.os.Build
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.provider.Settings
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowInsets
import android.view.WindowManager
import android.view.animation.LinearInterpolator
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.data.repository.BackgroundSettingsRepository
import kotlin.math.abs
import kotlin.math.roundToInt

/** Owns one optional system window. All mutations are made by the service on main. */
class ToolOverlayController(private val context: Context) {
    var onDismissByUser: (() -> Unit)? = null
    private val windows = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val positions = BackgroundSettingsRepository(context.applicationContext)
    private var content: OverlayContent? = null
    private var added = false
    private var placement: WindowManager.LayoutParams? = null
    private var session: String? = null
    private var motion: ObjectAnimator? = null
    private var downX = 0f
    private var downY = 0f
    private var startX = 0
    private var startY = 0
    private var preferredX = 0
    private var preferredY = 0
    private var dragging = false

    fun isShown(): Boolean = added
    fun hasOverlayPermission(): Boolean = Settings.canDrawOverlays(context)

    fun show(
        toolName: String?, status: String, isRunning: Boolean = true,
        outcome: ToolOutcome = ToolOutcome.Unknown, replyPreview: String? = null,
        sessionId: String? = null, toolTitle: String? = null,
    ) {
        if (!hasOverlayPermission()) { hide(); return }
        session = sessionId
        val view = content ?: OverlayContent().also { content = it }
        val label = toolTitle?.takeIf { it.isNotBlank() } ?: toolLabel(toolName)
        val reply = replyPreview?.takeIf { !isRunning && it.isNotBlank() }
        val ending = if (!isRunning && reply == null) completionLabel(outcome) else null
        view.bind(if (label.isNotEmpty() && ending != null) "$label — $ending" else label,
            status, reply, isRunning, outcome)
        val parameters = placement ?: WindowManager.LayoutParams(
            0, 0, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            if (Build.VERSION.SDK_INT >= 34) setCanPlayMoveAnimation(false)
            x = positions.getOverlayX().takeIf { it >= 0 } ?: dp(10)
            y = positions.getOverlayY().takeIf { it >= 0 }
                ?: (screenArea().displayHeight - dp(100))
            preferredX = x; preferredY = y
        }.also { placement = it }
        val previousHeight = parameters.height
        parameters.x = preferredX; parameters.y = preferredY
        fit(view, parameters)
        view.requestLayout()
        try {
            // Older Android versions lack the public switch for move animations.
            // Reattach on a height change so the new content never grows across a system bar.
            if (Build.VERSION.SDK_INT < 34 && added && previousHeight != parameters.height) {
                added = false
                windows.removeViewImmediate(view)
            }
            if (added) windows.updateViewLayout(view, parameters)
            else { windows.addView(view, parameters); added = true }
            animate(view, isRunning)
        } catch (_: RuntimeException) {
            hide()
        }
    }

    fun hide() {
        motion?.cancel()
        motion = null
        val view = content
        val remove = added
        added = false
        content = null
        placement = null
        session = null
        if (view != null && remove) {
            try { windows.removeViewImmediate(view) } catch (_: RuntimeException) { /* Already removed by the system. */ }
        }
    }

    fun onConfigurationChanged() {
        val view = content ?: return
        val parameters = placement ?: return
        fit(view, parameters)
        preferredX = parameters.x; preferredY = parameters.y
        positions.setOverlayPosition(parameters.x, parameters.y)
        try { windows.updateViewLayout(view, parameters) } catch (_: RuntimeException) { hide() }
    }

    private fun fit(view: View, parameters: WindowManager.LayoutParams) {
        val area = screenArea()
        val width = area.width.coerceAtLeast(1)
        val height = area.height.coerceAtLeast(1)
        parameters.width = (area.displayWidth / 2).coerceAtLeast(dp(180)).coerceAtMost(width)
        view.measure(View.MeasureSpec.makeMeasureSpec(parameters.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
        parameters.height = view.measuredHeight.coerceIn(1, height)
        val point = OverlayPosition.constrain(parameters.x, parameters.y, width, height,
            parameters.width, parameters.height)
        parameters.x = point.first
        parameters.y = point.second
    }

    private data class ScreenArea(val displayWidth: Int, val displayHeight: Int, val width: Int, val height: Int)

    @Suppress("DEPRECATION")
    private fun screenArea(): ScreenArea {
        if (Build.VERSION.SDK_INT >= 30) {
            val metrics = windows.currentWindowMetrics
            val insets = metrics.windowInsets.getInsetsIgnoringVisibility(
                WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            return ScreenArea(metrics.bounds.width(), metrics.bounds.height(),
                metrics.bounds.width() - insets.left - insets.right,
                metrics.bounds.height() - insets.top - insets.bottom)
        }
        val real = Point(); val usable = Point()
        windows.defaultDisplay.getRealSize(real)
        windows.defaultDisplay.getSize(usable)
        val statusBar = context.resources.getIdentifier("status_bar_height", "dimen", "android")
            .takeIf { it != 0 }?.let(context.resources::getDimensionPixelSize) ?: 0
        return ScreenArea(real.x, real.y, usable.x, usable.y - statusBar)
    }

    private fun animate(view: OverlayContent, running: Boolean) {
        if (running && motion != null) return
        motion?.cancel()
        motion = null
        view.mark.rotation = 0f
        if (running && ValueAnimator.areAnimatorsEnabled()) {
            motion = ObjectAnimator.ofFloat(view.mark, View.ROTATION, 0f, 360f).apply {
                duration = 2400
                repeatCount = ValueAnimator.INFINITE
                interpolator = LinearInterpolator()
                start()
            }
        }
    }

    private fun dismiss(openChat: Boolean) {
        if (!isShown()) return
        val destination = session
        hide()
        try {
            if (openChat) {
                val intent = Intent(context, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                if (!destination.isNullOrBlank()) intent.data = Uri.parse("senko://session/$destination")
                context.startActivity(intent)
            }
        } finally { onDismissByUser?.invoke() }
    }

    private fun touch(event: MotionEvent): Boolean {
        val parameters = placement ?: return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.rawX; downY = event.rawY
                startX = parameters.x; startY = parameters.y; dragging = false
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.rawX - downX
                val dy = event.rawY - downY
                val threshold = ViewConfiguration.get(context).scaledTouchSlop
                dragging = dragging || abs(dx) > threshold || abs(dy) > threshold
                if (dragging) {
                    parameters.x = startX + dx.roundToInt(); parameters.y = startY + dy.roundToInt()
                    val view = content ?: return true
                    fit(view, parameters)
                    preferredX = parameters.x; preferredY = parameters.y
                    try { windows.updateViewLayout(view, parameters) } catch (_: RuntimeException) { hide() }
                }
            }
            MotionEvent.ACTION_UP -> {
                if (dragging) positions.setOverlayPosition(parameters.x, parameters.y)
                else content?.performClick()
                dragging = false
            }
            MotionEvent.ACTION_CANCEL -> {
                if (dragging) positions.setOverlayPosition(parameters.x, parameters.y)
                dragging = false
            }
        }
        return true
    }

    private fun dp(value: Int) = (value * context.resources.displayMetrics.density).roundToInt()
    private fun toolLabel(tool: String?): String {
        val resource = when (tool) {
            "shell_execute" -> R.string.overlay_tool_shell
            "file_read" -> R.string.overlay_tool_file
            "file_write" -> R.string.overlay_tool_editor
            "file_edit" -> R.string.overlay_tool_edit
            "browser_use" -> R.string.overlay_tool_browser
            "read_image" -> R.string.overlay_tool_image
            "memory_write", "memory_get" -> R.string.overlay_tool_memory
            "web_search" -> R.string.overlay_tool_search
            else -> return tool.orEmpty()
        }
        return context.getString(resource)
    }
    private fun completionLabel(outcome: ToolOutcome): String? = when (outcome) {
        ToolOutcome.Success -> R.string.overlay_completion_completed
        ToolOutcome.Error -> R.string.overlay_completion_failed
        ToolOutcome.Timeout -> R.string.overlay_completion_timeout
        ToolOutcome.Cancelled -> R.string.overlay_completion_cancelled
        ToolOutcome.Unknown -> null
    }?.let(context::getString)

    private inner class OverlayContent : LinearLayout(context) {
        val mark = ImageView(context).apply {
            setImageResource(R.drawable.senko_mark)
            setPadding(dp(4), dp(4), dp(4), dp(4))
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.WHITE) }
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        private val lines = LinearLayout(context).apply { orientation = VERTICAL; gravity = Gravity.CENTER_VERTICAL }
        private val headingRow = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        private val heading = text(12f, Color.WHITE)
        private val status = text(10f, 0xffbdbdbd.toInt())
        private val reply = text(10f, 0xffbdbdbd.toInt())
        private val badge = SymbolView(false)
        private val close = SymbolView(true).apply {
            contentDescription = context.getString(R.string.overlay_dismiss)
            setOnClickListener { dismiss(false) }
        }
        init {
            orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(44)
            setPadding(dp(6), dp(6), dp(14), dp(6))
            background = GradientDrawable().apply {
                setColor(0xf21b1b1b.toInt()); cornerRadius = dp(24).toFloat()
                setStroke(dp(1).coerceAtLeast(1), 0xff424242.toInt())
            }
            addView(mark, LayoutParams(dp(26), dp(26)))
            addView(lines, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply { leftMargin = dp(6) })
            headingRow.addView(heading, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 1f))
            headingRow.addView(badge, LayoutParams(dp(12), dp(12)).apply { leftMargin = dp(3) })
            lines.addView(headingRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            lines.addView(status)
            lines.addView(reply)
            addView(close, LayoutParams(dp(14), dp(32)).apply { leftMargin = dp(10) })
            setOnClickListener { dismiss(true) }
            setOnTouchListener { _, event -> touch(event) }
        }
        private fun text(size: Float, color: Int) = TextView(context).apply {
            textSize = size; setTextColor(color); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
        }
        fun bind(title: String, state: String, preview: String?, running: Boolean, outcome: ToolOutcome) {
            heading.text = title
            headingRow.visibility = if (title.isEmpty()) View.GONE else View.VISIBLE
            status.text = state; status.visibility = if (state.isEmpty()) View.GONE else View.VISIBLE
            reply.text = preview; reply.visibility = if (preview == null) View.GONE else View.VISIBLE
            close.visibility = if (running) View.GONE else View.VISIBLE
            badge.outcome = outcome
            badge.visibility = if (running || outcome == ToolOutcome.Unknown || outcome == ToolOutcome.Cancelled) View.GONE else View.VISIBLE
        }
    }

    /** Decorative outcome/close strokes; all spoken content lives in native text nodes. */
    private inner class SymbolView(private val close: Boolean) : View(context) {
        var outcome = ToolOutcome.Unknown
            set(value) { field = value; invalidate() }
        private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE; strokeWidth = dp(1).coerceAtLeast(1) * 1.5f
            strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
        }
        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val size = minOf(width, height) * .65f
            val x = (width - size) / 2f; val y = (height - size) / 2f
            stroke.color = if (close) 0xffbdbdbd.toInt() else when (outcome) {
                ToolOutcome.Success -> 0xff66bb6a.toInt()
                ToolOutcome.Error, ToolOutcome.Timeout -> 0xffef5350.toInt()
                else -> 0xffbdbdbd.toInt()
            }
            if (!close && outcome == ToolOutcome.Success) {
                canvas.drawLine(x, y + size / 2, x + size / 3, y + size, stroke)
                canvas.drawLine(x + size / 3, y + size, x + size, y, stroke)
            } else {
                canvas.drawLine(x, y, x + size, y + size, stroke)
                canvas.drawLine(x, y + size, x + size, y, stroke)
            }
        }
    }
}

internal object OverlayPosition {
    fun constrain(x: Int, y: Int, availableWidth: Int, availableHeight: Int,
                  windowWidth: Int, windowHeight: Int): Pair<Int, Int> =
        x.coerceIn(0, (availableWidth - windowWidth).coerceAtLeast(0)) to
            y.coerceIn(0, (availableHeight - windowHeight).coerceAtLeast(0))
}
