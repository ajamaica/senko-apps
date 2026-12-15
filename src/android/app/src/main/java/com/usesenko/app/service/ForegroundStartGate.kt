package com.usesenko.app.service

/**
 * Orders stops after starts for a service started with startForegroundService.
 *
 * Android kills the process when such a service is stopped before its onStartCommand has called
 * startForeground. Chat presence flips off and on whenever MainActivity is recreated, and chat
 * streams request the service from background threads, so a stop can follow a start by a few
 * milliseconds. The gate counts starts that have not reached startForeground yet; a stop in that
 * window is held and applied by the last of them.
 *
 * Each start request, stop decision and stop call runs under one lock, so a start can never land
 * between a decision to stop and the stop itself.
 */
internal class ForegroundStartGate {
    private val lock = Any()
    private var pending = 0
    private var stopRequested = false

    /** Makes a startForegroundService [request]. A newer start cancels a held stop. */
    fun start(request: () -> Unit) = synchronized(lock) {
        pending++
        stopRequested = false
        try {
            request()
        } catch (error: RuntimeException) {
            // No onStartCommand will follow a start that threw, so it is not waited for.
            pending--
            throw error
        }
    }

    /** Runs [stopNow] when no start is pending and returns true; otherwise holds the stop. */
    fun stop(stopNow: () -> Unit): Boolean = synchronized(lock) {
        if (pending > 0) {
            stopRequested = true
            return false
        }
        stopNow()
        true
    }

    /**
     * One counted start has called startForeground. When it was the last pending start and a stop
     * was held, runs [stopNow] and returns true.
     */
    fun foregrounded(stopNow: () -> Unit): Boolean = synchronized(lock) {
        if (pending > 0) pending--
        if (pending > 0 || !stopRequested) return false
        stopRequested = false
        stopNow()
        true
    }
}
