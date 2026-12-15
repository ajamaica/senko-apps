package com.usesenko.app.office

import android.content.Context
import android.content.SharedPreferences
import com.usesenko.app.office.core.DocumentStore
import java.io.File

/** Where Senko Docs keeps documents and templates on this device. iOS mirror: OfficeEnvironment.swift. */
object OfficeEnvironment {
    /**
     * `/var/senko/shared/Documents` in the agent's Linux view (see
     * SandboxKernel.registerGlobalBindMounts); SenkoDocumentsProvider exposes it
     * to the system file picker.
     */
    fun documentsDir(context: Context): File = File(context.filesDir, "senko-global/shared/Documents")

    fun store(context: Context): DocumentStore = DocumentStore(documentsDir(context))

    /** The Office settings ("office"), such as the documents whose preserved banner was seen. */
    fun preferences(context: Context): SharedPreferences = context.getSharedPreferences("office", Context.MODE_PRIVATE)

    /** Starter templates bundled from src/shared/docs/templates, in picker order. */
    val TEMPLATE_NAMES = listOf("blank", "letter", "resume", "report")

    fun template(context: Context, name: String): ByteArray =
        context.assets.open("office-templates/$name.docx").use { it.readBytes() }
}
