package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.theme.SenkoMotion

/**
 * The launch animation: the launch screen's mark flies to its place in Home's header while Home's own pieces settle
 * in. Only the decision and the timings live here, matching iOS `BootAnimation`; `BootAnimationHost` draws them.
 */
object BootAnimation {
    /** What is known about this launch. The animation plays only when every field has its default. */
    data class Launch(
        val coldStart: Boolean = true,
        val landsOnHome: Boolean = true,
        val showsOnboarding: Boolean = false,
        val locked: Boolean = false,
        val reduceMotion: Boolean = false,
        val underTest: Boolean = false,
    )

    fun shouldPlay(launch: Launch): Boolean = launch == Launch()

    /** Home's pieces, in the order they arrive. */
    enum class Piece { RequestEntry, Header, Tiles, Rest }

    /** The mark waits this long at the launch pose, so the hand-off from the launch screen is not seen. */
    const val HOLD_MS = 120
    /** The mark's flight to the header. */
    const val DOCK_MS = SenkoMotion.ENTRANCE
    /** The gap between one tile and the next. */
    const val TILE_STAGGER_MS = SenkoMotion.STAGGER_STEP
    /** How far a piece rises into place, in dp. */
    const val RISE_DP = SenkoMotion.RISE
    /** With no word that the launch screen has gone by now, the animation plays. */
    const val LONGEST_WAIT_MS = 600
    private const val LAST_TILE = 5

    fun startMs(piece: Piece): Int = when (piece) {
        Piece.RequestEntry -> 280
        Piece.Header -> 450
        Piece.Tiles -> 500
        Piece.Rest -> 650
    }

    fun durationMs(piece: Piece): Int = when (piece) {
        Piece.Header -> SenkoMotion.STANDARD
        Piece.RequestEntry, Piece.Tiles, Piece.Rest -> SenkoMotion.EMPHASIZED
    }

    /** The moment the last piece (the sixth tile) has landed. */
    val TOTAL_MS: Int = maxOf(
        startMs(Piece.Tiles) + LAST_TILE * TILE_STAGGER_MS + durationMs(Piece.Tiles),
        startMs(Piece.Rest) + durationMs(Piece.Rest))

    /** How far a piece has come at [timeMs], eased, 0…1. Tiles pass their place in the card. */
    fun progress(piece: Piece, index: Int = 0, timeMs: Int): Float {
        val start = startMs(piece) + index * TILE_STAGGER_MS
        return eased(timeMs, start, durationMs(piece))
    }

    /** How far the mark has flown at [timeMs], eased, 0…1. */
    fun dockProgress(timeMs: Int): Float = eased(timeMs, HOLD_MS, DOCK_MS)

    private fun eased(timeMs: Int, startMs: Int, durationMs: Int): Float =
        SenkoMotion.Ease.transform(((timeMs - startMs).toFloat() / durationMs).coerceIn(0f, 1f))

    /** The launch image's mark fills this share of the image (its 64-unit drawing in a 108-unit canvas). */
    const val MARK_SHARE = 64f / 108f

    /** The flying image's side: from the launch image's to the one that puts its mark over a header mark. */
    fun flightSide(launchSide: Float, markSide: Float, progress: Float): Float =
        launchSide + (markSide / MARK_SHARE - launchSide) * progress

    /** The flying image's centre on one axis. */
    fun flightCentre(launchCentre: Float, markCentre: Float, progress: Float): Float =
        launchCentre + (markCentre - launchCentre) * progress

    /** Set by the first activity that arms: a launch animates once per run. */
    @Volatile var playedThisProcess: Boolean = false
}
