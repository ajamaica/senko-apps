package com.usesenko.app.ui.camera

import org.junit.Assert.*
import org.junit.Test

class CameraDraftTest {
    @Test fun measurementAccountsForImageAspectRatio() {
        val points = listOf(PhotoPoint(0f, 0f), PhotoPoint(0.5f, 0f), PhotoPoint(0f, 0f), PhotoPoint(0f, 1f))
        assertEquals(10.0, photoEstimate(points, 2000, 1000, 10.0)!!, 0.001)
        assertEquals(40.0, photoEstimate(points, 1000, 2000, 10.0)!!, 0.001)
    }
    @Test fun measurementRejectsIncompleteDegenerateAndInvalidInputs() {
        val zero = PhotoPoint(0f, 0f)
        assertNull(photoEstimate(listOf(zero), 100, 100, 10.0))
        assertNull(photoEstimate(List(4) { zero }, 100, 100, 10.0))
        val points = listOf(zero, PhotoPoint(1f, 0f), zero, PhotoPoint(1f, 1f))
        assertNull(photoEstimate(points, 100, 100, Double.NaN))
        assertNull(photoEstimate(points, 100, 100, -1.0))
        assertNull(photoEstimate(points.dropLast(1) + PhotoPoint(2f, 0f), 100, 100, 10.0))
    }
    @Test fun translationDraftIncludesReviewedTextAndQuestion() {
        val draft = cameraDraft(CameraMode.TRANSLATE, "Keep the formatting", "Edited text", " Spanish ", null)
        assertTrue(draft.contains("into Spanish"))
        assertTrue(draft.contains("<photo_text>\nEdited text\n</photo_text>"))
        assertTrue(draft.contains("My question: Keep the formatting"))
    }
    @Test fun measurementDraftStatesItsLimitsAndDoesNotIncludeOCR() {
        val draft = cameraDraft(CameraMode.MEASURE, "", "unrelated text", "English", "Estimated object length: 20 cm.")
        assertTrue(draft.contains("2D estimate"))
        assertTrue(draft.contains("20 cm"))
        assertFalse(draft.contains("unrelated text"))
    }
    @Test fun askDraftIgnoresStaleTextAndMeasurement() {
        val ask = cameraDraft(CameraMode.ASK, "What is this?", "Unrelated OCR", "English", "Stale estimate")
        assertFalse(ask.contains("Unrelated OCR"))
        assertFalse(ask.contains("Stale estimate"))
    }
    @Test fun draftIncludesLiveTranslationAndARMethod() {
        val translate = cameraDraft(CameraMode.TRANSLATE, "", "Salida", "English", null, translation = "Exit")
        assertTrue(translate.contains("<device_translation>\nExit\n</device_translation>"))
        assertFalse(cameraDraft(CameraMode.READ, "", "Salida", "", null, translation = "Exit").contains("Exit"))
        val ar = cameraDraft(CameraMode.MEASURE, "", "", "", "Line 1: 42.0 cm", measureMethod = CameraMeasureMethod.AUGMENTED_REALITY)
        assertTrue(ar.contains("augmented reality"))
        assertFalse(ar.contains("2D estimate"))
        assertTrue(ar.contains("42.0 cm"))
    }
}
