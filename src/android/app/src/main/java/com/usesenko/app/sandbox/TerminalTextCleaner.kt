package com.usesenko.app.sandbox

object TerminalSanitizer {
    fun sanitize(raw: String): String {
        val result = StringBuilder(raw.length)
        val line = StringBuilder()
        var column = 0
        var position = 0
        var bell = raw.indexOf('\u0007')
        val lastStringTerminator = raw.lastIndexOf("\u001b\\")
        while (position < raw.length) {
            val character = raw[position]
            if (character == '\u001b' && position + 1 < raw.length) {
                when (raw[position + 1]) {
                    '[' -> {
                        var end = position + 2
                        while (end < raw.length && (raw[end] in '0'..'9' || raw[end] == ';')) end++
                        if (end < raw.length && raw[end].isAsciiLetter()) {
                            position = end + 1
                            continue
                        }
                    }
                    ']' -> {
                        while (bell >= 0 && bell < position + 2) bell = raw.indexOf('\u0007', bell + 1)
                        // Preserve the recorded OSC precedence: BEL wins, and an
                        // OSC without BEL extends through the last string terminator.
                        if (bell >= 0) {
                            position = bell + 1
                            continue
                        }
                        if (lastStringTerminator >= position + 2) {
                            position = lastStringTerminator + 2
                            continue
                        }
                    }
                    '(', ')' -> {
                        // Character-set selection, e.g. the ESC ( B that tput sgr0 prints.
                        if (position + 2 < raw.length && raw[position + 2] in "012AB") {
                            position += 3
                            continue
                        }
                    }
                    else -> if (raw[position + 1].isAsciiLetter()) {
                        position += 2
                        continue
                    }
                }
            }
            position++
            when {
                character == '\r' -> column = 0
                character == '\n' -> {
                    result.append(line).append('\n')
                    line.setLength(0)
                    column = 0
                }
                else -> {
                    if (column < line.length) line.setCharAt(column, character) else line.append(character)
                    column++
                }
            }
        }
        // Residual controls participate in carriage-return column positions;
        // remove them only after all overwrites have been applied.
        result.append(line)
        val visible = StringBuilder(result.length)
        for (character in result) {
            if (character == '\n' || character == '\t' || character >= ' ') visible.append(character)
        }
        // A guest pipe fault prints the word "null": drop lines that hold only
        // that word, and any run of it glued to other text.
        val text = visible.split('\n').filterNot { it.trim() == "null" }.joinToString("\n").replace(repeatedNull, "")
        val cleaned = StringBuilder(text.length)
        var newlines = 0
        for (character in text) {
            if (character == '\n') {
                newlines++
                if (newlines <= 2) cleaned.append(character)
            } else {
                newlines = 0
                cleaned.append(character)
            }
        }
        return cleaned.toString().trim()
    }

    private val repeatedNull = Regex("(?:null){2,}")

    fun truncateIfNeeded(output: String, maxChars: Int = 50000): String {
        if (output.length <= maxChars) return output
        val side = maxChars / 2
        return output.substring(0, side) +
            "\n\n[... ${output.length - maxChars} characters omitted ...]\n\n" +
            output.substring(output.length - side)
    }

    private fun Char.isAsciiLetter() = this in 'A'..'Z' || this in 'a'..'z'
}
