package com.usesenko.app.decks.office

/**
 * An icon's outline from `ui.icons`: absolute M/L/Q/C/Z path data in a 24 × 24 box, drawn as a round-capped,
 * round-joined stroke [stroke] wide (never filled). Pure: the gallery turns [segments] into its platform path.
 * iOS twin: SlideIconPath.swift.
 */
class SlideIconPath(val segments: List<Segment>, val stroke: Float) {
    sealed interface Segment
    data class Move(val x: Float, val y: Float) : Segment
    data class Line(val x: Float, val y: Float) : Segment
    data class Quad(val cx: Float, val cy: Float, val x: Float, val y: Float) : Segment
    data class Cubic(val c1x: Float, val c1y: Float, val c2x: Float, val c2y: Float, val x: Float, val y: Float) : Segment
    data object Close : Segment

    companion object {
        /** The box the engine draws its icons in. */
        const val BOX = 24f

        private val TOKEN = Regex("""[MLQCZ]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?""")

        /**
         * [data]'s segments, or null when it is not such a path: an unknown command (relative ones included), a command
         * short of numbers, a number that is not finite, a path that does not start with a move, or nothing drawn. A
         * command followed by more numbers repeats (a move's further pairs are lines, as in SVG). [stroke] outside 0…8
         * falls back to 2.
         */
        fun parse(data: String, stroke: Float = 2f): SlideIconPath? {
            if (data.any { it.isLetter() && it !in "MLQCZeE" }) return null
            val tokens = TOKEN.findAll(data).map { it.value }.toList()
            if (tokens.isEmpty()) return null
            val segments = mutableListOf<Segment>()
            var command = ' '
            var at = 0
            fun numbers(count: Int): List<Float>? {
                if (at + count > tokens.size) return null
                val values = tokens.subList(at, at + count).map { it.toFloatOrNull()?.takeIf(Float::isFinite) ?: return null }
                at += count
                return values
            }
            while (at < tokens.size) {
                val token = tokens[at]
                if (token.length == 1 && token[0] in "MLQCZ") {
                    command = token[0]
                    at++
                    if (command == 'Z') { segments += Close; command = ' ' }
                    else if (at >= tokens.size || tokens[at][0] in "MLQCZ") return null
                    continue
                }
                when (command) {
                    'M' -> { val n = numbers(2) ?: return null; segments += Move(n[0], n[1]); command = 'L' }
                    'L' -> { val n = numbers(2) ?: return null; segments += Line(n[0], n[1]) }
                    'Q' -> { val n = numbers(4) ?: return null; segments += Quad(n[0], n[1], n[2], n[3]) }
                    'C' -> { val n = numbers(6) ?: return null; segments += Cubic(n[0], n[1], n[2], n[3], n[4], n[5]) }
                    else -> return null
                }
            }
            if (segments.firstOrNull() !is Move || segments.none { it !is Move && it !is Close }) return null
            return SlideIconPath(segments, if (stroke > 0f && stroke <= 8f) stroke else 2f)
        }
    }
}
