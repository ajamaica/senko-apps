package com.usesenko.app.ui.voice

import java.util.Locale

/** Side 0 is language A (right bubble, also "you" in Senko); side 1 is language B (left bubble, also Senko). */
internal const val SIDE_A = 0
internal const val SIDE_B = 1

internal enum class TurnState { TRANSLATING, DONE, FAILED }

/**
 * One bubble in a Translate or Senko conversation. Translate turns show [translatedText]
 * large with [sourceText] above it; Senko turns only use [sourceText].
 */
internal data class VoiceTurn(
    val id: Long,
    val side: Int,
    val sourceLanguage: String,
    val targetLanguage: String?,
    val sourceText: String,
    val translatedText: String? = null,
    val state: TurnState = TurnState.DONE,
    val usedFallback: Boolean = false,
)

internal object VoiceConversation {
    fun other(side: Int) = 1 - side

    /** The language a side speaks and the one its words are translated into. */
    fun languages(side: Int, a: String, b: String) = if (side == SIDE_A) a to b else b to a

    /**
     * Who actually spoke. The recognizer listens in [listeningSide]'s language, but when
     * language ID is confident the words were in the other side's language, that side spoke.
     */
    fun spokenSide(listeningSide: Int, detected: String?, confidence: Float, a: String, b: String): Int {
        if (detected == null || confidence <= 0.8f) return listeningSide
        val code = VoiceLanguageCatalog.translateCode(detected)
        val listening = VoiceLanguageCatalog.translateCode(if (listeningSide == SIDE_A) a else b)
        val otherCode = VoiceLanguageCatalog.translateCode(if (listeningSide == SIDE_A) b else a)
        return if (code == otherCode && code != listening) other(listeningSide) else listeningSide
    }

    /** Plain-text transcript for copy and share. Translate turns list both languages. */
    fun export(turns: List<VoiceTurn>, name: (String) -> String, speaker: (Int) -> String? = { null }): String =
        turns.filter { it.sourceText.isNotBlank() }.joinToString("\n\n") { turn ->
            val label = speaker(turn.side)
            if (label != null) "$label: ${turn.sourceText}"
            else buildString {
                append(name(turn.sourceLanguage)).append(": ").append(turn.sourceText)
                val translated = turn.translatedText
                if (!translated.isNullOrBlank() && turn.targetLanguage != null) {
                    append('\n').append(name(turn.targetLanguage)).append(": ").append(translated)
                }
            }
        }
}

/** Languages offered in the pickers: what both speech recognition and on-device translation can do. */
internal object VoiceLanguageCatalog {
    /** ML Kit translate code for a BCP-47 tag (`es-MX` → `es`), normalising Java's legacy codes. */
    fun translateCode(tag: String): String = when (val language = Locale.forLanguageTag(tag).language.lowercase()) {
        "iw" -> "he"
        "in" -> "id"
        "ji" -> "yi"
        else -> language
    }

    /**
     * Speech locales whose language can be translated on device, plus translatable
     * languages the recognizer didn't list (typed only), deduplicated in that order.
     * With no speech locales at all, every translatable language is offered.
     */
    fun build(speechTags: List<String>, translateCodes: Set<String>, extras: List<String> = emptyList()): List<String> {
        val result = LinkedHashSet<String>()
        (speechTags + extras).filter { translateCode(it) in translateCodes }.forEach { result += it }
        val covered = result.map(::translateCode).toSet()
        translateCodes.filter { it !in covered }.sorted().forEach { result += it }
        return result.toList()
    }

    /** Region only when it tells two offered tags apart: "Japanese", but "Spanish (Spain)". */
    fun label(tag: String, all: List<String>, display: Locale = Locale.getDefault()): String {
        val locale = Locale.forLanguageTag(tag)
        val code = translateCode(tag)
        val ambiguous = all.count { translateCode(it) == code } > 1
        val text = if (ambiguous && locale.country.isNotEmpty()) locale.getDisplayName(display) else locale.getDisplayLanguage(display)
        return text.replaceFirstChar { it.titlecase(display) }.ifBlank { tag }
    }

    fun matches(tag: String, query: String, label: String): Boolean {
        val q = query.trim()
        if (q.isEmpty()) return true
        return label.contains(q, ignoreCase = true) || tag.contains(q, ignoreCase = true) ||
            Locale.forLanguageTag(tag).getDisplayLanguage(Locale.forLanguageTag(tag)).contains(q, ignoreCase = true)
    }
}

/** "Enter text" in the bubble's own language, like the system translator. */
internal object VoicePlaceholders {
    private val enterText = mapOf(
        "ja" to "テキストを入力", "es" to "Introducir texto", "en" to "Enter text", "fr" to "Saisir du texte",
        "de" to "Text eingeben", "it" to "Inserisci testo", "pt" to "Inserir texto", "zh" to "输入文本",
        "ko" to "텍스트 입력", "ru" to "Введите текст", "ar" to "أدخل النص", "hi" to "पाठ दर्ज करें",
        "id" to "Masukkan teks", "th" to "ป้อนข้อความ", "tr" to "Metin girin", "pl" to "Wpisz tekst",
        "ro" to "Introduceți text", "nl" to "Tekst invoeren", "ms" to "Masukkan teks", "fil" to "Maglagay ng text",
        "tl" to "Maglagay ng text", "vi" to "Nhập văn bản",
        "af" to "Voer teks in",
        "sq" to "Fut tekst",
        "be" to "Увядзіце тэкст",
        "bg" to "Въведете текст",
        "bn" to "লেখা লিখুন",
        "ca" to "Introdueix text",
        "hr" to "Unesite tekst",
        "cs" to "Zadejte text",
        "da" to "Indtast tekst",
        "eo" to "Enigu tekston",
        "et" to "Sisesta tekst",
        "fi" to "Kirjoita tekstiä",
        "gl" to "Introducir texto",
        "ka" to "შეიყვანეთ ტექსტი",
        "el" to "Εισαγάγετε κείμενο",
        "gu" to "ટેક્સ્ટ દાખલ કરો",
        "ht" to "Antre tèks",
        "he" to "הזן טקסט",
        "hu" to "Írjon be szöveget",
        "is" to "Sláðu inn texta",
        "ga" to "Cuir téacs isteach",
        "kn" to "ಪಠ್ಯವನ್ನು ನಮೂದಿಸಿ",
        "lv" to "Ievadiet tekstu",
        "lt" to "Įveskite tekstą",
        "mk" to "Внесете текст",
        "mt" to "Daħħal it-test",
        "mr" to "मजकूर प्रविष्ट करा",
        "no" to "Skriv inn tekst",
        "nb" to "Skriv inn tekst",
        "fa" to "متن را وارد کنید",
        "sk" to "Zadajte text",
        "sl" to "Vnesite besedilo",
        "sv" to "Ange text",
        "sw" to "Ingiza maandishi",
        "ta" to "உரையை உள்ளிடவும்",
        "te" to "వచనాన్ని నమోదు చేయండి",
        "uk" to "Введіть текст",
        "ur" to "متن درج کریں",
        "cy" to "Rhowch destun",
        "am" to "ጽሑፍ ያስገቡ",
        "eu" to "Idatzi testua",
        "sr" to "Унесите текст",
        "ml" to "ടെക്സ്റ്റ് നൽകുക",
        "pa" to "ਟੈਕਸਟ ਦਰਜ ਕਰੋ",
        "ne" to "पाठ प्रविष्ट गर्नुहोस्",
        "si" to "පෙළ ඇතුළත් කරන්න",
        "km" to "បញ្ចូលអត្ថបទ",
        "lo" to "ປ້ອນຂໍ້ຄວາມ",
        "my" to "စာသားထည့်ပါ",
    )

    /** Null when the language isn't in the table; callers fall back to the app's own "Enter text". */
    fun enterText(tag: String): String? {
        val locale = Locale.forLanguageTag(tag.replace('_', '-'))
        val code = VoiceLanguageCatalog.translateCode(tag.replace('_', '-'))
        if (code == "zh" && (locale.script == "Hant" || (locale.script.isEmpty() && locale.country in setOf("TW", "HK", "MO")))) return "輸入文字"
        return enterText[code]
    }
}
