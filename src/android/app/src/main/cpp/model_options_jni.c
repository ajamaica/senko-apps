#include <jni.h>
#include "senko_model_options.h"

JNIEXPORT jbyteArray JNICALL Java_com_usesenko_app_sandbox_offload_NativeModelOptions_call(
    JNIEnv *env, jobject self, jint action, jbyteArray input) {
    (void)self;
    if (!input) {
        jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (cls) (*env)->ThrowNew(env, cls, "Invalid model options input");
        return NULL;
    }
    jsize len = (*env)->GetArrayLength(env, input);
    jbyte *bytes = len ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (len && !bytes) return NULL;
    MoResult result = mo_resolve((uint32_t)action, (const uint8_t *)bytes, (size_t)len);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = NULL;
    if (result.status || result.len > INT32_MAX) {
        jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (cls) (*env)->ThrowNew(env, cls, "Unable to resolve model options");
    } else {
        output = (*env)->NewByteArray(env, (jsize)result.len);
        if (output && result.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)result.len, (const jbyte *)result.data);
    }
    mo_release(result.data, result.len);
    return output;
}
