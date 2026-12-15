#include <jni.h>
#include "senko_skill_archive.h"

JNIEXPORT jbyteArray JNICALL Java_com_usesenko_app_data_repository_NativeSkillArchive_call(
    JNIEnv *env, jobject self, jint action, jbyteArray input) {
    (void)self;
    if (!input || (*env)->GetArrayLength(env, input) > (64 << 20)) {
        jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (cls) (*env)->ThrowNew(env, cls, "Invalid skill archive input");
        return NULL;
    }
    jsize len = (*env)->GetArrayLength(env, input);
    jbyte *bytes = len ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (len && !bytes) return NULL;
    SaResult result = sa_call((uint32_t)action, (const uint8_t *)bytes, (size_t)len);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = NULL;
    if (result.status || result.len > (64 << 20)) {
        jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (cls) (*env)->ThrowNew(env, cls, "Invalid or oversized skill archive");
    } else {
        output = (*env)->NewByteArray(env, (jsize)result.len);
        if (output && result.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)result.len, (const jbyte *)result.data);
    }
    sa_release(result.data, result.len);
    return output;
}
