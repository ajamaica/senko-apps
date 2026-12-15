package com.usesenko.app.ui.terminal.emulator

sealed class ParsedAction {
    data class Printable(val codePoint: Int) : ParsedAction()
    data class ControlChar(val byte: Int) : ParsedAction()
    data class CsiDispatch(val params: IntArray, val intermediate: Char?, val finalByte: Char) : ParsedAction()
    data class EscDispatch(val char: Char) : ParsedAction()
    data class OscDispatch(val command: Int, val payload: String) : ParsedAction()
}

/** Incremental byte decoder. Packet boundaries never terminate a pending sequence. */
class AnsiParser {
    private enum class Phase { TEXT, ESCAPE, ESCAPE_SUFFIX, PARAMETERS, OSC_NUMBER, OSC_TEXT }
    private var phase = Phase.TEXT
    private var continuation = 0
    private var scalar = 0
    private val parameters = ArrayList<Int>()
    private var number = 0
    private var numberPresent = false
    private var qualifier: Char? = null
    private val payload = StringBuilder()

    fun reset() {
        phase = Phase.TEXT
        continuation = 0
        scalar = 0
        clearParameters()
        payload.setLength(0)
    }

    private fun clearParameters() {
        parameters.clear()
        number = 0
        numberPresent = false
        qualifier = null
    }

    fun feed(bytes: ByteArray, len: Int, action: (ParsedAction) -> Unit) {
        for (index in 0 until len) accept(bytes[index].toInt() and 255, action)
    }

    private fun accept(value: Int, send: (ParsedAction) -> Unit) {
        if (phase == Phase.OSC_TEXT) {
            when (value) {
                7, 27 -> {
                    send(ParsedAction.OscDispatch(number, payload.toString()))
                    payload.setLength(0)
                    phase = if (value == 27) Phase.ESCAPE else Phase.TEXT
                }
                else -> if (value >= 32 && value != 127) payload.append(value.toChar())
            }
            return
        }
        if (value == 27) {
            phase = Phase.ESCAPE
            continuation = 0
            return
        }
        when (phase) {
            Phase.TEXT -> text(value, send)
            Phase.ESCAPE -> when (value) {
                91 -> { clearParameters(); phase = Phase.PARAMETERS }
                93 -> { number = 0; payload.setLength(0); phase = Phase.OSC_NUMBER }
                in 32..47 -> phase = Phase.ESCAPE_SUFFIX
                else -> { if (value in 48..126) send(ParsedAction.EscDispatch(value.toChar())); phase = Phase.TEXT }
            }
            Phase.ESCAPE_SUFFIX -> { if (value in 48..126) send(ParsedAction.EscDispatch(value.toChar())); phase = Phase.TEXT }
            Phase.PARAMETERS -> when (value) {
                in 48..57 -> { number = number * 10 + value - 48; numberPresent = true }
                59 -> { parameters.add(number); number = 0; numberPresent = false }
                in 32..47, in 60..63 -> qualifier = value.toChar()
                in 64..126 -> {
                    if (numberPresent) parameters.add(number)
                    send(ParsedAction.CsiDispatch(parameters.toIntArray(), qualifier, value.toChar()))
                    phase = Phase.TEXT
                }
                else -> phase = Phase.TEXT
            }
            Phase.OSC_NUMBER -> when (value) {
                in 48..57 -> number = number * 10 + value - 48
                59 -> phase = Phase.OSC_TEXT
                else -> phase = Phase.TEXT
            }
            Phase.OSC_TEXT -> Unit
        }
    }

    private fun text(value: Int, send: (ParsedAction) -> Unit) {
        if (continuation > 0) {
            if (value in 128..191) {
                scalar = (scalar shl 6) or (value and 63)
                continuation--
                if (continuation == 0) send(ParsedAction.Printable(scalar))
                return
            }
            continuation = 0
        }
        when (value) {
            in 0..31 -> send(ParsedAction.ControlChar(value))
            in 32..126 -> send(ParsedAction.Printable(value))
            in 192..223 -> { continuation = 1; scalar = value and 31 }
            in 224..239 -> { continuation = 2; scalar = value and 15 }
            in 240..247 -> { continuation = 3; scalar = value and 7 }
        }
    }
}
