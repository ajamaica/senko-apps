package com.usesenko.app.ui.camera

import android.graphics.Bitmap
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions

/** The bundled text readers. Each reads one script (and Latin letters beside it); none reads them all. */
internal enum class CameraScript {
    LATIN, JAPANESE, CHINESE, KOREAN, DEVANAGARI;

    fun reader(): TextRecognizer = TextRecognition.getClient(when (this) {
        LATIN -> TextRecognizerOptions.DEFAULT_OPTIONS
        JAPANESE -> JapaneseTextRecognizerOptions.Builder().build()
        CHINESE -> ChineseTextRecognizerOptions.Builder().build()
        KOREAN -> KoreanTextRecognizerOptions.Builder().build()
        DEVANAGARI -> DevanagariTextRecognizerOptions.Builder().build()
    })

    companion object {
        /** The reader for a language the user chose, by its tag. */
        fun of(language: String): CameraScript = when (language.substringBefore('-').lowercase()) {
            "ja" -> JAPANESE
            "zh" -> CHINESE
            "ko" -> KOREAN
            "hi", "mr", "ne" -> DEVANAGARI
            else -> LATIN
        }

        /**
         * The readers Translate runs: the chosen language's, or every one when the language is to be detected, since
         * a translator is pointed at signs in scripts the phone isn't set to. Read keeps the Latin reader.
         */
        fun forTranslate(source: String?): List<CameraScript> = source?.let { listOf(of(it)) } ?: entries
    }
}

/** The text of a still photo, by the readers Translate would run on it. */
internal suspend fun readPhotoText(bitmap: Bitmap, scripts: List<CameraScript>): String {
    val image = InputImage.fromBitmap(bitmap, 0)
    var best = ""
    for (script in scripts) {
        val reader = script.reader()
        try {
            val text = reader.process(image).await().text
            if (text.count(Char::isLetter) > best.count(Char::isLetter)) best = text
        } finally { reader.close() }
    }
    return best
}
