package com.usesenko.app.ui.editor

import androidx.compose.material.icons.materialIcon
import androidx.compose.material.icons.materialPath
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder

/**
 * Editor glyphs Material has no match for. The keyframe is a plain rhombus (`M12,3 L21,12 L12,21 L3,12 Z`): outlined
 * (2-unit stroke) where the property has no keyframe, filled where it has one, as iOS's `diamond` / `diamond.fill`.
 * Material's `Diamond` is a faceted gem whose two variants read the same at small sizes. Built like Material's own icons
 * (filled paths the caller tints); the 2-unit mitred stroke is drawn as the ring between two rhombi √2 outside and inside it.
 */
object EditorGlyphs {
    private const val RADIUS = 9f
    private const val HALF_STROKE = 1.4142135f

    /** The rhombus about (12, 12) whose corners sit [radius] from its centre. */
    private fun PathBuilder.rhombus(radius: Float) {
        moveTo(12f, 12f - radius); lineTo(12f + radius, 12f); lineTo(12f, 12f + radius); lineTo(12f - radius, 12f); close()
    }

    val Keyframe: ImageVector by lazy {
        materialIcon("Keyframe") {
            materialPath(pathFillType = PathFillType.EvenOdd) { rhombus(RADIUS + HALF_STROKE); rhombus(RADIUS - HALF_STROKE) }
        }
    }

    /** Trim: an In bracket and an Out bracket about a clip bar (iOS `timeline.selection`); Material's `Straighten` reads
     *  as a ruler. Filled shapes, so it reads the same at 18 dp. */
    val Trim: ImageVector by lazy {
        materialIcon("Trim") {
            materialPath {
                fun rect(l: Float, t: Float, r: Float, b: Float) { moveTo(l, t); lineTo(r, t); lineTo(r, b); lineTo(l, b); close() }
                // [ : the In edge.
                rect(3f, 4f, 5f, 20f); rect(5f, 4f, 9f, 6f); rect(5f, 18f, 9f, 20f)
                // ] : the Out edge.
                rect(19f, 4f, 21f, 20f); rect(15f, 4f, 19f, 6f); rect(15f, 18f, 19f, 20f)
                // The clip between them.
                rect(8f, 10.5f, 16f, 13.5f)
            }
        }
    }

    val KeyframeFilled: ImageVector by lazy {
        materialIcon("KeyframeFilled") { materialPath { rhombus(RADIUS + HALF_STROKE) } }
    }
}
