#include <jni.h>
#include "senko_runtime.h"

JNIEXPORT jobject JNICALL Java_com_usesenko_app_sandbox_NativeRustRuntime_call(
    JNIEnv *env, jobject self, jint action, jlong session, jbyteArray input) {
    (void)self;
    if (!input) {
        jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (cls) (*env)->ThrowNew(env, cls, "Runtime input must not be null");
        return NULL;
    }
    jsize len = (*env)->GetArrayLength(env, input);
    if (len > 65536) {
        jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (cls) (*env)->ThrowNew(env, cls, "Runtime input exceeds 64 KiB");
        return NULL;
    }
    jbyte *bytes = len ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (len && !bytes) return NULL;
    SrResult result = sr_call((uint32_t)action, (uint64_t)session, (const uint8_t *)bytes, (size_t)len);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = (*env)->NewByteArray(env, (jsize)result.len);
    if (output && result.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)result.len, (const jbyte *)result.data);
    sr_release(result.buffer);
    jobject reply = NULL;
    if (!(*env)->ExceptionCheck(env)) {
        jclass cls = (*env)->FindClass(env, "com/usesenko/app/sandbox/RustRuntimeReply");
        jmethodID constructor = cls ? (*env)->GetMethodID(env, cls, "<init>", "(IIJJII[B)V") : NULL;
        if (constructor) reply = (*env)->NewObject(env, cls, constructor, (jint)result.status, (jint)result.code,
            (jlong)result.session, (jlong)result.value, (jint)result.stdout_len, (jint)result.stderr_len, output);
    }
    if (!reply && result.session && (action == SR_CREATE || action == SR_FILES_OPEN)) {
        SrResult closed = sr_call(action == SR_CREATE ? SR_CLOSE : SR_FILES_CLOSE, result.session, NULL, 0);
        sr_release(closed.buffer);
    }
    return reply;
}

JNIEXPORT void JNICALL Java_com_usesenko_app_sandbox_NativeRustRuntime_cancel(
    JNIEnv *env, jobject self, jlong session) {
    (void)env; (void)self;
    sr_cancel((uint64_t)session);
}
