package com.usesenko.app.office.docs.core

/** One raw `wd_call` result, built by cpp/docs_jni.c through the `(IJJ[B)V` constructor. */
internal class DocsNativeResult(
    @JvmField val status: Int,
    @JvmField val session: Long,
    @JvmField val revision: Long,
    @JvmField val bytes: ByteArray,
)

/**
 * The JNI entry into libsenko_core_jni.so for Docs (`wd_call`, src/shared/core/include/senko_docs.h).
 * Internal: app code goes through [DocsEngine], whose core thread ([DocsEngine.onCore]) is the only
 * caller, never the main thread. A null or empty [input] is passed as length 0. Returns null, with a
 * Java exception pending or thrown, only when the JVM itself failed.
 */
internal object DocsNative {
    init {
        System.loadLibrary("senko_core_jni")
    }

    @JvmStatic
    external fun call(action: Int, id: Long, revision: Long, input: ByteArray?): DocsNativeResult?
}
