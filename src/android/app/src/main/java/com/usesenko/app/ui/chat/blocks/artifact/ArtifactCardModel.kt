package com.usesenko.app.ui.chat.blocks.artifact

/** Display logic of the artifact card, kept free of Compose so it is JVM-testable (iOS: ArtifactCardModel). */
object ArtifactCardModel {
    /** 12 vertical padding + 48 header + 16 error line, plus 36 for a description. */
    fun cardHeightDp(block: ArtifactBlock): Int = 12 + 48 + 16 + (if (block.description != null) 36 else 0)
}
