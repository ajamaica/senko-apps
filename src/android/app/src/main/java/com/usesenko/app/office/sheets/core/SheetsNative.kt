package com.usesenko.app.office.sheets.core

/** One raw `ss_call` result, built by cpp/sheets_jni.c through the `(IJJ[B)V` constructor. */
internal class SheetsNativeResult(
    @JvmField val status: Int,
    @JvmField val session: Long,
    @JvmField val revision: Long,
    @JvmField val bytes: ByteArray,
)

/**
 * The JNI entry into libsenko_core_jni.so. Internal: app code goes through [SheetsEngine], whose
 * core thread ([SheetsEngine.onCore]) is the only caller, never the main thread. A null or empty
 * [input] is passed as length 0. Returns null, with a Java exception pending or thrown, only
 * when the JVM itself failed.
 */
internal object SheetsNative {
    init {
        System.loadLibrary("senko_core_jni")
    }

    @JvmStatic
    external fun call(action: Int, id: Long, revision: Long, input: ByteArray?): SheetsNativeResult?
}
