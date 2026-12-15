package com.usesenko.app.sandbox.offload

import com.usesenko.app.sandbox.NativeOffloadRequest

/**
 * Proof that the location check passed for a request: [readDeviceLocation] takes one, and only [check] makes one,
 * after asking under Location for the request's own chat. The constructor is private, so no code can read the
 * device location without having passed the check.
 */
class LocationPass private constructor() {
    companion object {
        /** A pass when the person allows Location for [request]'s chat (asking if needed), else null. */
        fun check(display: String, request: NativeOffloadRequest?): LocationPass? =
            if (OffloadGate.allow("location", display, request?.sessionId)) LocationPass() else null
    }
}
