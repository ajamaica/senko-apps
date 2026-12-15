#include <jni.h>
#include <stdint.h>
#include "senko_sheets.h"

/* A Java-side failure after a successful create or open must not strand the session. */
static void discard_created_session(jint action, const SsResult *result) {
    if ((action == SS_CREATE || action == SS_OPEN) && result->status == SS_OK && result->session) {
        (void)ss_call(SS_CLOSE, result->session, 0, NULL, 0);
    }
}

/* SheetsNativeResult and its (IJJ[B)V constructor, looked up once and kept as a global ref. The
 * constructor id is published last (release/acquire), so a reader that sees it sees the class. */
static jclass result_type;
static jmethodID result_constructor;

static jmethodID result_class(JNIEnv *env) {
    jmethodID constructor = __atomic_load_n(&result_constructor, __ATOMIC_ACQUIRE);
    if (constructor) return constructor;
    jclass local = (*env)->FindClass(env, "com/usesenko/app/office/sheets/core/SheetsNativeResult");
    if (!local) return NULL;
    constructor = (*env)->GetMethodID(env, local, "<init>", "(IJJ[B)V");
    jclass global = constructor ? (jclass)(*env)->NewGlobalRef(env, local) : NULL;
    (*env)->DeleteLocalRef(env, local);
    if (!global) return NULL;
    jclass previous = NULL;
    if (!__atomic_compare_exchange_n(&result_type, &previous, global, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        (*env)->DeleteGlobalRef(env, global); /* another thread got there first */
    }
    __atomic_store_n(&result_constructor, constructor, __ATOMIC_RELEASE);
    return constructor;
}

/* The JNI entry for SheetsNative.call (Kotlin: office/sheets/core/SheetsNative.kt). A null or
 * empty input reaches ss_call as NULL with length 0. The input array is pinned or copied until
 * ss_call returns. The output is copied into a new Java array, and the core's buffer is released
 * on every path, even when the JVM fails; then NULL is returned with any Java exception pending. */
JNIEXPORT jobject JNICALL
Java_com_usesenko_app_office_sheets_core_SheetsNative_call(
    JNIEnv *env, jclass owner, jint action, jlong id, jlong revision, jbyteArray input) {
    (void)owner;
    /* Before ss_call, so a JVM failure here never leaves a call applied with no answer. */
    jmethodID constructor = result_class(env);
    if (!constructor) return NULL;
    jsize length = input ? (*env)->GetArrayLength(env, input) : 0;
    jbyte *bytes = length ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (length && !bytes) return NULL;
    SsResult r = ss_call((uint32_t)action, (uint64_t)id, (uint64_t)revision,
                         (const uint8_t *)bytes, (size_t)length);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = r.len <= INT32_MAX ? (*env)->NewByteArray(env, (jsize)r.len) : NULL;
    if (output && r.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)r.len, (const jbyte *)r.data);
    if (r.buffer) (void)ss_call(SS_RELEASE, r.buffer, 0, NULL, 0);
    if (!output || (*env)->ExceptionCheck(env)) {
        discard_created_session(action, &r);
        return NULL;
    }
    jobject object = (*env)->NewObject(env, __atomic_load_n(&result_type, __ATOMIC_ACQUIRE), constructor,
                                       (jint)r.status, (jlong)r.session, (jlong)r.revision, output);
    if (!object || (*env)->ExceptionCheck(env)) {
        discard_created_session(action, &r);
        return NULL;
    }
    return object;
}
