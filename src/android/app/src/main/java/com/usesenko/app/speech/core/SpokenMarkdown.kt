package com.usesenko.app.speech

/** Converts display markup to text suitable for synthesized speech. */
object VoiceTextSanitizer {
    data class LinkPhrases(val linkToHost: String = "link to %s", val bareLink: String = "link")

    fun sanitize(text: String, phrases: LinkPhrases = LinkPhrases()): String {
        fun spokenLink(url: String): String = hostOf(url).let { host ->
            if (host.isEmpty()) phrases.bareLink else phrases.linkToHost.format(host)
        }
        var spoken = text.replace(Regex("```[\\s\\S]*?```"), " ")
        spoken = spoken.replace(Regex("!?\\[([^]]*)]\\(([^)\\s]+)[^)]*\\)")) {
            it.groupValues[1].takeIf(String::isNotBlank) ?: spokenLink(it.groupValues[2])
        }
        spoken = spoken.replace(Regex("https?://[^\\s)\\]]+")) { spokenLink(it.value) }
        spoken = spoken.replace(Regex("(?m)^\\s{0,3}#{1,6}\\s+"), "")
        spoken = spoken.replace(Regex("(?m)^[ \\t]*[| :_-]{3,}[ \\t]*$"), "")
        spoken = spoken.replace(Regex("(?m)^[ \\t]{0,3}(?:>[ \\t]*|[-+*][ \\t]+|[0-9]+[.)][ \\t]+)"), "")
        spoken = spoken.replace(Regex("__([^_]+)__"), "$1")
        spoken = spoken.replace(Regex("(?<![\\p{L}\\p{N}_])_+|_+(?![\\p{L}\\p{N}_])"), "")
        spoken = spoken.replace(Regex("[*~`]+"), "").replace('|', ' ')
        val audible = buildString {
            spoken.codePoints().forEach { point ->
                if (silentRanges.any { point in it }) append(' ') else appendCodePoint(point)
            }
        }
        return audible.replace(Regex("[ \\t]{2,}"), " ")
            .replace(Regex("[ \\t]*\\n[ \\t]*"), "\n").trim()
    }

    internal fun hostOf(url: String): String = url.substringAfter("://", url)
        .substringBefore('/').substringBefore('?').substringBefore('#')
        .substringAfterLast('@').substringBefore(':').removePrefix("www.")

    private val silentRanges = listOf(
        0x200B..0x200F, 0xFE00..0xFE0F, 0x2190..0x21FF, 0x2300..0x23FF,
        0x2460..0x24FF, 0x2500..0x257F, 0x2580..0x259F, 0x25A0..0x25FF,
        0x2600..0x26FF, 0x2700..0x27BF, 0x2B00..0x2BFF, 0x1F000..0x1FAFF,
        0xE0000..0xE007F, 0x20E3..0x20E3,
    )
}
