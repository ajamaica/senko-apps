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
import com.usesenko.app.ui.sessions.pinnedHomeTasks

/** Local launcher only: no model requests or microphone use until the app opens. */
class SenkoWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { update(context, manager, it) }
    }
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        update(context, manager, id)
    }

    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            manager.getAppWidgetIds(ComponentName(context, SenkoWidgetProvider::class.java))
                .forEach { update(context, manager, it) }
        }
        private fun update(context: Context, manager: AppWidgetManager, id: Int) {
            val views = if (Build.VERSION.SDK_INT >= 31) {
                RemoteViews(mapOf(SizeF(156f, 48f) to layout(context, false, oneLine = true), SizeF(140f, 140f) to layout(context, false), SizeF(280f, 140f) to layout(context, true), SizeF(280f, 220f) to layout(context, true, tall = true)))
            } else {
                val options = manager.getAppWidgetOptions(id)
                layout(context,
                    wide = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) >= 280,
                    tall = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT) >= 220,
                    oneLine = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT) < 140,
                )
            }
            manager.updateAppWidget(id, views)
        }
        private fun pending(context: Context, route: String): PendingIntent {
            // Voice goes through the non-exported entry, which mints its microphone ticket at tap time (VoiceStart).
            if (route == "voice_chat") return PendingIntent.getActivity(context, 1, Intent(context, com.usesenko.app.system.VoiceEntryActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val intent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse("senko://action/$route")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        internal fun layout(context: Context, wide: Boolean, tall: Boolean = false, oneLine: Boolean = false): RemoteViews {
            val views = RemoteViews(context.packageName, if (oneLine) R.layout.senko_widget_row else if (wide && tall) R.layout.senko_widget_tall else if (wide) R.layout.senko_widget else R.layout.senko_widget_compact)
            views.setOnClickPendingIntent(R.id.widget_root, pending(context, "new_chat"))
            views.setOnClickPendingIntent(R.id.widget_new, pending(context, "new_chat"))
            views.setOnClickPendingIntent(R.id.widget_voice, pending(context, "voice_chat"))
            if (wide && !oneLine) {
                val pins = pinnedHomeTasks(context).take(if (tall) 4 else 2)
                if (tall) {
                    views.setViewVisibility(R.id.widget_task_row_0, if (pins.isEmpty()) View.GONE else View.VISIBLE)
                    views.setViewVisibility(R.id.widget_task_row_1, if (pins.size > 2) View.VISIBLE else View.GONE)
                }
                val rows = listOf(R.id.widget_task_0, R.id.widget_task_1, R.id.widget_task_2, R.id.widget_task_3)
                rows.forEachIndexed { index, row ->
                    val task = pins.getOrNull(index)
                    views.setViewVisibility(row, if (task == null) View.GONE else View.VISIBLE)
                    if (task != null) {
                        views.setTextViewText(row, context.getString(task.title))
                        val icon = when (task.category) {
                            "Calendar" -> R.drawable.widget_calendar
                            "Contacts" -> R.drawable.widget_person
                            "Games" -> R.drawable.widget_game
                            "Reminders", "Alarms" -> R.drawable.widget_bell
                            "Places" -> R.drawable.widget_location
                            "Research" -> R.drawable.widget_search
                            "Files" -> R.drawable.widget_file
                            else -> R.drawable.widget_action
                        }
                        views.setTextViewCompoundDrawables(row, icon, 0, 0, 0)
                        views.setInt(row, "setCompoundDrawablePadding", ((if (tall) 10 else 6) * context.resources.displayMetrics.density).toInt())
                        views.setContentDescription(row, context.getString(R.string.tasks_draft_1_s, context.getString(task.title)))
                        views.setOnClickPendingIntent(row, pending(context, "task?id=${Uri.encode(task.id)}"))
                    }
                }
                views.setViewVisibility(R.id.widget_empty, if (pins.isEmpty()) View.VISIBLE else View.GONE)
            }
            return views
        }
    }
}
