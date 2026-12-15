package com.usesenko.app.ui

import coil.request.ImageRequest
import coil.size.Precision

object DisplayBitmapLimits {
    const val MAX_DISPLAY_EDGE_PX = 4096

    /**
     * A very tall image in a scrolling column would otherwise decode at its intrinsic size and
     * crash the canvas. Inexact, so Coil may stop at a power-of-two sample and never scales up.
     */
    fun ImageRequest.Builder.limitDisplaySize(): ImageRequest.Builder =
        size(MAX_DISPLAY_EDGE_PX, MAX_DISPLAY_EDGE_PX).precision(Precision.INEXACT)
}
