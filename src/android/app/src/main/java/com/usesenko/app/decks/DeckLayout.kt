package com.usesenko.app.decks

/** Window-local pixel coordinates from WindowInfoTracker; never a device-width guess. */
object DeckLayout {
    data class Rect(val left: Int, val top: Int, val right: Int, val bottom: Int) {
        val width get() = (right - left).coerceAtLeast(0)
        val height get() = (bottom - top).coerceAtLeast(0)
    }
    fun regions(width: Int, height: Int, hinges: List<Rect>): List<Rect> {
        var regions = listOf(Rect(0,0,width,height))
        for (hinge in hinges) {
            regions = regions.flatMap { region ->
                if (hinge.right < region.left || hinge.left > region.right || hinge.bottom < region.top || hinge.top > region.bottom) listOf(region)
                else if (hinge.height >= hinge.width) listOf(
                    Rect(region.left,region.top,hinge.left.coerceIn(region.left,region.right),region.bottom),
                    Rect(hinge.right.coerceIn(region.left,region.right),region.top,region.right,region.bottom))
                else listOf(
                    Rect(region.left,region.top,region.right,hinge.top.coerceIn(region.top,region.bottom)),
                    Rect(region.left,hinge.bottom.coerceIn(region.top,region.bottom),region.right,region.bottom))
            }
        }
        return regions.filter { it.width > 0 && it.height > 0 }
    }
    fun safeRegion(width: Int, height: Int, hinges: List<Rect>): Rect =
        regions(width,height,hinges).maxByOrNull { it.width.toLong() * it.height } ?: Rect(0,0,width,height)
}
