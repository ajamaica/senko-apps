package com.usesenko.app.terminal

object SenkoUrlMarker {
    fun extract(text: String): Pair<String, List<String>> {
        val prefix = "\u001b]1337;SenkoOpenURL="
        val visible = StringBuilder()
        val urls = ArrayList<String>()
        var copiedThrough = 0
        var searchFrom = 0
        while (true) {
            val start = text.indexOf(prefix, searchFrom)
            if (start < 0) break
            val payload = start + prefix.length
            var end = payload
            while (end < text.length && text[end] != '\u0007' && text[end] != '\u001b') end++
            val terminatorLength = when {
                end == text.length -> 0
                text[end] == '\u0007' -> 1
                end + 1 < text.length && text[end + 1] == '\\' -> 2
                else -> 0
            }
            if (terminatorLength == 0) {
                searchFrom = start + 1
                continue
            }
            visible.append(text, copiedThrough, start)
            if (end > payload) urls.add(text.substring(payload, end))
            copiedThrough = end + terminatorLength
            searchFrom = copiedThrough
        }
        if (copiedThrough == 0) return text to urls
        return visible.append(text, copiedThrough, text.length).toString() to urls
    }
}
