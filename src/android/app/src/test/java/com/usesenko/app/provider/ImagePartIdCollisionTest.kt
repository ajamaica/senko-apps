package com.usesenko.app.provider

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Two image arrays whose identity hashes are equal are still two images: the request budget must not
 * elide a kept image because an older, dropped one shares its hash, nor point its note at the other's path.
 */
class ImagePartIdCollisionTest {
    /** Two distinct arrays with the same identity hash (a birthday search: about 60,000 small arrays). */
    private fun collidingPair(): Pair<ByteArray, ByteArray> {
        val seen = HashMap<Int, ByteArray>()
        repeat(5_000_000) {
            val array = ByteArray(1)
            val earlier = seen.putIfAbsent(System.identityHashCode(array), array)
            if (earlier != null) return earlier to array
        }
        throw AssertionError("no identity hash collision found")
    }

    @Test fun twoArraysSharingAnIdentityHashAreTwoImages() {
        val (old, new) = collidingPair()
        assertEquals(System.identityHashCode(old), System.identityHashCode(new))
        assertNotEquals(ImageBudget.ImagePartId.of(old), ImageBudget.ImagePartId.of(new))
        val plan = ImageBudget.planRequestBudget(
            listOf(ImageBudget.BudgetImage(old, "/old", "image/png"), ImageBudget.BudgetImage(new, "/new", "image/png")),
            maxBytes = 1,
        )
        assertEquals(setOf(ImageBudget.ImagePartId.of(old)), plan.droppedIds)
        assertTrue("the kept image is not dropped with the other", ImageBudget.ImagePartId.of(new) !in plan.droppedIds)
        assertEquals(mapOf(ImageBudget.ImagePartId.of(old) to "/old"), plan.droppedPaths)
    }

    @Test fun anArrayKeepsItsIdForAsLongAsItLives() {
        val image = byteArrayOf(1, 2, 3)
        val first = ImageBudget.ImagePartId.of(image)
        repeat(10_000) { ImageBudget.ImagePartId.of(ByteArray(1)) }
        System.gc()
        assertEquals(first, ImageBudget.ImagePartId.of(image))
    }
}
