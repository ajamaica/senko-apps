package com.usesenko.app.crash

import android.app.Activity
import android.app.AlertDialog
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.usesenko.app.R
import java.io.File

internal enum class CrashReportMethod { EMAIL, SHARE, SAVE }

internal object CrashRecoveryDialogs {
    private fun Activity.dp(value: Int): Int = (resources.displayMetrics.density * value).toInt()

    private fun style(activity: Activity, dialog: AlertDialog) {
        val color = TypedValue()
        activity.theme.resolveAttribute(android.R.attr.colorBackground, color, true)
        dialog.window?.setBackgroundDrawable(GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = 24 * activity.resources.displayMetrics.density
            setColor(color.data)
        })
    }

    fun pick(activity: Activity, dismiss: () -> Unit, selected: (List<File>) -> Unit) {
        val choices = mutableListOf<Pair<File, CheckBox>>()
        val list = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(activity.dp(20), activity.dp(8), activity.dp(20), activity.dp(8))
        }
        fun section(title: Int, files: List<File>, checked: Boolean, dated: Boolean) {
            if (files.isEmpty()) return
            list.addView(TextView(activity).apply {
                text = activity.getString(title)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                alpha = .6f
                setPadding(0, if (dated) 0 else activity.dp(12), 0, activity.dp(4))
            })
            files.forEach { file ->
                val checkbox = CheckBox(activity).apply {
                    text = CrashReportFiles.label(file, dated)
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                    isChecked = checked
                }
                choices.add(file to checkbox)
                list.addView(checkbox)
            }
        }
        section(R.string.crash_freq_pick_section_crashes, CrashReportFiles.crashes(activity).filter { it.lastModified() >= System.currentTimeMillis() - 86_400_000L }.take(10), true, true)
        section(R.string.crash_freq_pick_section_logs, CrashReportFiles.applicationLogs(activity), false, false)
        val scroll = ScrollView(activity).apply {
            layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            addView(list)
        }
        val dialog = AlertDialog.Builder(activity).setTitle(R.string.crash_freq_pick_files_title).setView(scroll)
            .setPositiveButton(R.string.crash_freq_pick_continue) { _, _ -> selected(choices.filter { it.second.isChecked }.map { it.first }) }
            .setNegativeButton(R.string.crash_freq_dialog_dismiss) { _, _ -> dismiss() }
            .setOnCancelListener { dismiss() }.show()
        style(activity, dialog)
    }

    fun method(activity: Activity, count: Int, dismiss: () -> Unit, selected: (CrashReportMethod) -> Unit) {
        val list = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(activity.dp(8), activity.dp(8), activity.dp(8), activity.dp(8))
        }
        // Before a way to send is chosen: what such files can contain, in the words of the log page's share question.
        list.addView(TextView(activity).apply {
            text = activity.getString(R.string.log_share_confirm_text)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            alpha = .8f
            setPadding(activity.dp(20), activity.dp(4), activity.dp(20), activity.dp(12))
        })
        val dialog = AlertDialog.Builder(activity).setTitle(activity.getString(R.string.crash_freq_method_title, count))
            .setView(list).setNegativeButton(R.string.crash_freq_dialog_dismiss) { _, _ -> dismiss() }
            .setOnCancelListener { dismiss() }.create()
        for ((method, title, icon) in listOf(
            Triple(CrashReportMethod.EMAIL, R.string.crash_freq_method_email, R.drawable.ic_crash_email),
            Triple(CrashReportMethod.SHARE, R.string.crash_freq_method_share, R.drawable.ic_crash_share),
            Triple(CrashReportMethod.SAVE, R.string.crash_freq_method_save, R.drawable.ic_crash_save),
        )) {
            list.addView(TextView(activity).apply {
                text = activity.getString(title)
                setCompoundDrawablesRelativeWithIntrinsicBounds(icon, 0, 0, 0)
                compoundDrawablePadding = activity.dp(16)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                setPadding(activity.dp(20), activity.dp(16), activity.dp(20), activity.dp(16))
                gravity = Gravity.CENTER_VERTICAL
                isClickable = true
                isFocusable = true
                background = activity.getDrawable(android.R.drawable.list_selector_background)
                setOnClickListener { dialog.dismiss(); selected(method) }
            })
        }
        dialog.show()
        style(activity, dialog)
    }
}
