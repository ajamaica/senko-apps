package com.usesenko.app.widget

import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkHandler
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SenkoWidgetTest {
    @Test fun layoutsInflateWithPinsAndEmptyStateAtBothSizes() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        // This test changes local preferences: only run on a disposable emulator.
        check(android.os.Build.FINGERPRINT.contains("generic") || android.os.Build.MODEL.contains("sdk"))
        val prefs = context.getSharedPreferences("home_tasks", 0)
        val before = prefs.getString("pins_v1", null)
        try {
            for (pins in listOf("event,contacts,chess,flappy", "")) {
                prefs.edit().putString("pins_v1", pins).commit()
                for (wide in listOf(false, true)) instrumentation.runOnMainSync {
                    val host = FrameLayout(context)
                    val view = SenkoWidgetProvider.layout(context, wide).apply(context, host)
                    val density = context.resources.displayMetrics.density
                    val width = ((if (wide) 320 else 160) * density).toInt()
                    val height = (180 * density).toInt()
                    view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
                    view.layout(0, 0, width, height)
                    assertNotNull(view.findViewById<View>(R.id.widget_voice))
                    if (wide && pins.isNotEmpty()) assertEquals("Add an event", view.findViewById<TextView>(R.id.widget_task_0).text)
                    if (wide && pins.isEmpty()) assertEquals(View.VISIBLE, view.findViewById<View>(R.id.widget_empty).visibility)
                    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                    view.draw(Canvas(bitmap))
                    java.io.File(context.filesDir, "widget-${wide}-${pins.isEmpty()}.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                    bitmap.recycle()
                }
            }
        } finally { prefs.edit().apply { if (before == null) remove("pins_v1") else putString("pins_v1", before) }.commit() }
    }
    @Test fun routesOnlyAcceptKnownTasks() {
        assertEquals(DeepLinkAction.NewTaskChat("chess"), DeepLinkHandler.parse(Uri.parse("senko://action/task?id=chess")))
        assertEquals(DeepLinkAction.Unknown, DeepLinkHandler.parse(Uri.parse("senko://action/task?id=unknown")))
        assertEquals(DeepLinkAction.NewVoiceChat, DeepLinkHandler.parse(Uri.parse("senko://action/voice_chat")))
    }
}
