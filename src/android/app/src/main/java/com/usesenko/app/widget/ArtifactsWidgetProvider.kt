package com.usesenko.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.ui.preview.ArtifactStore
import com.usesenko.app.ui.preview.ArtifactPreviews

class ArtifactsWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) { ids.forEach { update(context, manager, it) } }
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) { update(context, manager, id) }
    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            manager.getAppWidgetIds(ComponentName(context, ArtifactsWidgetProvider::class.java)).forEach { update(context, manager, it) }
        }
        private fun pending(context: Context, id: String? = null): PendingIntent {
            val uri = Uri.Builder().scheme("senko").authority("artifacts").apply { if (id != null) appendQueryParameter("id", id) }.build()
            return PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW; data = uri
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        private fun update(context: Context, manager: AppWidgetManager, id: Int) {
            val views = if (Build.VERSION.SDK_INT >= 31) RemoteViews(mapOf(
                SizeF(156f, 48f) to layout(context, true, 1),
                SizeF(280f, 48f) to layout(context, true, 2),
                SizeF(156f, 140f) to layout(context, false, 1),
                SizeF(280f, 140f) to layout(context, false, 2),
                SizeF(280f, 220f) to layout(context, false, 4),
            )) else {
                val options = manager.getAppWidgetOptions(id)
                layout(context, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT) < 140, 2)
            }
            manager.updateAppWidget(id, views)
        }
        internal fun layout(context: Context, row: Boolean, count: Int): RemoteViews {
            // A widget sits outside the lock, so it can't show what's behind it.
            val items = if (com.usesenko.app.security.AppLock.isEnabled(context)) emptyList() else ArtifactStore(context).items.take(count)
            val view = RemoteViews(context.packageName, if (row) R.layout.artifact_widget_row else R.layout.artifact_widget)
            view.setOnClickPendingIntent(R.id.artifact_widget_root, pending(context))
            view.setViewVisibility(R.id.artifact_widget_empty, if (items.isEmpty()) View.VISIBLE else View.GONE)
            if (!row) {
                view.setViewVisibility(R.id.artifact_widget_row_0, if (items.isEmpty()) View.GONE else View.VISIBLE)
                view.setViewVisibility(R.id.artifact_widget_row_1, if (items.size > 2) View.VISIBLE else View.GONE)
            }
            val cells = listOf(R.id.artifact_widget_item_0, R.id.artifact_widget_item_1, R.id.artifact_widget_item_2, R.id.artifact_widget_item_3)
            val titles = listOf(R.id.artifact_widget_title_0, R.id.artifact_widget_title_1, R.id.artifact_widget_title_2, R.id.artifact_widget_title_3)
            val images = listOf(R.id.artifact_widget_image_0, R.id.artifact_widget_image_1, R.id.artifact_widget_image_2, R.id.artifact_widget_image_3)
            cells.take(if (row) 2 else 4).forEachIndexed { index, cell ->
                val item = items.getOrNull(index)
                view.setViewVisibility(cell, if (item == null) View.GONE else View.VISIBLE)
                if (item != null) {
                    view.setTextViewText(if (row) cell else titles[index], item.title)
                    view.setContentDescription(cell, "Open ${item.title}")
                    view.setOnClickPendingIntent(cell, pending(context, ArtifactPreviews.id(item.url)))
                    if (!row) {
                        val options = android.graphics.BitmapFactory.Options().apply { inSampleSize = 2 }
                        val bitmap = android.graphics.BitmapFactory.decodeFile(ArtifactPreviews.file(context, item.url).path, options)
                        if (bitmap != null) view.setImageViewBitmap(images[index], bitmap)
                    }
                }
            }
            return view
        }
    }
}
