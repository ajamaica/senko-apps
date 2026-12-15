package com.usesenko.app.office.sheets.core

import android.icu.text.DecimalFormatSymbols
import android.text.format.DateFormat
import org.json.JSONArray
import org.json.JSONObject
import java.text.DateFormatSymbols
import java.util.Locale

/** The device's number and date conventions as `SS_SET_LOCALE` JSON (iOS: SheetsLocale.swift). */
object SheetsLocale {
    /** Senko's app languages: English plus the 22 translations. */
    val appLanguages = listOf("en", "ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant")

    fun json(locale: Locale = Locale.getDefault()): String {
        val number = DecimalFormatSymbols.getInstance(locale)
        val dates = DateFormatSymbols.getInstance(locale)
        return JSONObject()
            // The char getters (API 24): the String ones need API 28 and minSdk is 26.
            .put("decimalSeparator", number.decimalSeparator.toString())
            .put("groupingSeparator", number.groupingSeparator.toString())
            .put("monthNames", JSONArray(dates.months.take(12)))
            .put("monthAbbreviations", JSONArray(dates.shortMonths.take(12)))
            .put("dayNames", JSONArray(dates.weekdays.drop(1).take(7)))
            .put("dayAbbreviations", JSONArray(dates.shortWeekdays.drop(1).take(7)))
            .put("datePattern", DateFormat.getBestDateTimePattern(locale, "yMd"))
            .toString()
    }
}
