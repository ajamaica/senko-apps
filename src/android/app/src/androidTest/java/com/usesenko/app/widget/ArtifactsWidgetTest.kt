package com.usesenko.app.widget

import android.net.Uri
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkHandler
import com.usesenko.app.ui.preview.ArtifactStore
import com.usesenko.app.ui.preview.ArtifactPreviews
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ArtifactsWidgetTest {
    @Test fun persistedPinsRenderAndUnpinAcrossWidgetSizes() {
        check(android.os.Build.FINGERPRINT.contains("generic") || android.os.Build.MODEL.contains("sdk"))
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val prefs = context.getSharedPreferences("pinned_artifacts", 0)
        val before = prefs.getString("items", null)
        try {
            prefs.edit().remove("items").commit()
            instrumentation.runOnMainSync {
                val store = ArtifactStore(context)
                store.toggle("javascript:alert(1)", "Invalid")
                assertTrue(store.items.isEmpty())
                for (i in 0..3) store.toggle("file:///artifact-$i.html", "Creation $i")
                assertEquals(4, ArtifactStore(context).items.size)
                for ((row, count) in listOf(true to 1, true to 2, false to 1, false to 2, false to 4)) {
                    val view = ArtifactsWidgetProvider.layout(context, row, count).apply(context, FrameLayout(context))
                    assertEquals(View.GONE, view.findViewById<View>(R.id.artifact_widget_empty).visibility)
                    assertEquals("Creation 3", view.findViewById<TextView>(if (row) R.id.artifact_widget_item_0 else R.id.artifact_widget_title_0).text)
                    if (!row) assertEquals(if (count > 2) View.VISIBLE else View.GONE, view.findViewById<View>(R.id.artifact_widget_row_1).visibility)
                }
                for (i in 0..3) store.toggle("file:///artifact-$i.html", "Creation $i")
                assertTrue(ArtifactStore(context).items.isEmpty())
                for (row in listOf(true, false)) {
                    val view = ArtifactsWidgetProvider.layout(context, row, 2).apply(context, FrameLayout(context))
                    assertEquals(View.VISIBLE, view.findViewById<View>(R.id.artifact_widget_empty).visibility)
                }
            }
        } finally { prefs.edit().apply { if (before == null) remove("items") else putString("items", before) }.commit() }
    }
    @Test fun linksUseStableOpaqueIdentifiers() {
        val id = ArtifactPreviews.id("file:///artifact.html")
        assertEquals(64, id.length)
        assertEquals(id, ArtifactPreviews.id("file:///artifact.html"))
        assertNotEquals(id, ArtifactPreviews.id("file:///another.html"))
        assertEquals(DeepLinkAction.OpenArtifact(id), DeepLinkHandler.parse(Uri.parse("senko://artifacts?id=$id")))
    }
}
