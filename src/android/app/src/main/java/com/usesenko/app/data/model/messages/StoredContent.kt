package com.usesenko.app.data.model

import kotlinx.serialization.Serializable

@Serializable
data class MediaRef(val id: String, val relativePath: String, val mimeType: String, val originalFileName: String? = null)
