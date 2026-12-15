package com.usesenko.app.provider

import org.junit.Assert.*
import org.junit.Test
import kotlin.random.Random

class ImageBudgetPlannerTest {
    @Test fun `payload packing consumes each candidate once and returns only admitted payloads`() {
        val visits = mutableListOf<String>()
        val candidates = sequenceOf("123456", "12345", "1234").map { visits.add(it); it }
        val packed = ImageBudgetPlanner.pack(candidates, 10) { it.length.toLong() }
        assertEquals(listOf("123456", "12345", "1234"), visits)
        assertEquals(listOf("123456", "1234"), packed.kept)
        assertEquals(listOf(1), packed.droppedPositions)
    }

    @Test fun `message selection skips oversized items but admits later smaller items`() {
        val result = ImageBudgetPlanner.select(listOf(6, 5, 4), 10)
        assertEquals(listOf(0, 2), result.keptIndices)
        assertEquals(listOf(1), result.droppedIndices)
        assertEquals(10L, result.keptBytes)
        assertEquals(5L, result.droppedBytes)
    }

    @Test fun `request selection reserves space for newest occurrences`() {
        val result = ImageBudgetPlanner.select(listOf(4, 5, 6), 10, newestFirst = true)
        assertEquals(listOf(2, 0), result.keptIndices)
        assertEquals(listOf(1), result.droppedIndices)
    }

    @Test fun `empty zero exact and negative budgets retain their boundary semantics`() {
        assertEquals(emptyList<Int>(), ImageBudgetPlanner.select(emptyList(), 10).keptIndices)
        assertEquals(listOf(0, 2), ImageBudgetPlanner.select(listOf(0, 1, 0), 0).keptIndices)
        assertEquals(emptyList<Int>(), ImageBudgetPlanner.select(listOf(0, 1), -1).keptIndices)
        assertEquals(listOf(0), ImageBudgetPlanner.select(listOf(5, 1), 5).keptIndices)
        assertEquals(listOf(0), ImageBudgetPlanner.select(listOf(Long.MAX_VALUE, 1), Long.MAX_VALUE).keptIndices)
    }

    @Test fun `random selections conserve byte totals and respect requested priority`() {
        val random = Random(481)
        repeat(500) {
            val sizes = List(random.nextInt(30)) { random.nextLong(100) }
            val capacity = random.nextLong(300)
            val reverse = random.nextBoolean()
            val result = ImageBudgetPlanner.select(sizes, capacity, reverse)
            assertTrue(result.keptBytes <= capacity)
            assertEquals(sizes.sum(), result.keptBytes + result.droppedBytes)
            assertEquals(sizes.indices.toList(), (result.keptIndices + result.droppedIndices).sorted())
            // Every rejected image was too large at its turn, even if smaller
            // lower-priority images could be admitted afterwards.
            var remaining = capacity
            for (index in if (reverse) sizes.indices.reversed() else sizes.indices) {
                if (index in result.keptIndices) remaining -= sizes[index]
                else assertTrue(sizes[index] > remaining)
            }
        }
    }

    @Test fun `request adapter caps sizes and preserves duplicate identity path selection`() {
        val shared = ByteArray(4)
        val images = listOf(
            ImageBudget.BudgetImage(shared, "/old", "image/png"),
            ImageBudget.BudgetImage(shared, "/new", "image/png"),
            ImageBudget.BudgetImage(ByteArray(6), "/latest", "image/png"),
        )
        val plan = ImageBudget.planRequestBudget(images, 6)
        assertEquals(1, plan.droppedCount) // The API counts identities, not occurrences.
        assertEquals("/old", plan.droppedPaths[ImageBudget.ImagePartId.of(shared)])
        assertEquals(8L, plan.elidedBytes)
        assertEquals(6L, plan.keptBytes)
        val large = ImageBudget.BudgetImage(ByteArray(ImageBudget.MAX_PER_IMAGE_BYTES.toInt() + 1), null, "image/png")
        val capped = ImageBudget.planRequestBudget(listOf(large), ImageBudget.MAX_PER_IMAGE_BYTES)
        assertFalse(capped.mutated)
        assertEquals(ImageBudget.MAX_PER_IMAGE_BYTES, capped.keptBytes)
    }
}
