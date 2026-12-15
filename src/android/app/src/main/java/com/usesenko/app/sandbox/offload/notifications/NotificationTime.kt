package com.usesenko.app.sandbox.offload

import java.text.SimpleDateFormat
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale

internal object NotificationTime {
    fun parse(text: String): Long? = runCatching {
        OffsetDateTime.parse(text, DateTimeFormatter.ISO_DATE_TIME).toInstant().toEpochMilli()
    }.recoverCatching {
        LocalDateTime.parse(text, DateTimeFormatter.ISO_DATE_TIME).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
    }.getOrNull()

    fun format(time: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).format(Date(time))
}
