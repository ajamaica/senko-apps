#include <jni.h>
#include "senko_images.h"

/* Failed Java result construction must not orphan a successfully opened session. */
static void discard_created_session(jint action, const SiResult *result) {
    if ((action == SI_IMPORT || action == SI_OPEN || action == SI_CREATE || action == SI_IMPORT_FILE) && result->status == SI_OK && result->session) {
        (void)si_call(SI_CLOSE, result->session, 0, NULL, 0);
    }
}

/* JNI arrays stay pinned/copied until si_call returns. All native outputs are
 * copied and released even if JVM allocation fails or a Java exception occurs. */
JNIEXPORT jobject JNICALL
Java_com_usesenko_app_images_core_PhotoCraftSession_nativeCall(
    JNIEnv *env, jclass owner, jint action, jlong id, jlong revision, jbyteArray input) {
    (void)owner;
    jsize length = input ? (*env)->GetArrayLength(env, input) : 0;
    const jsize limit = action == SI_APPLY ? 1024 :
        (action == SI_RUN || action == SI_EDIT || action == SI_CREATE || action == SI_PREPARE_EDIT || action == SI_STAGE_PREVIEW ||
         action == SI_LAYER_PREVIEW || action == SI_COMMIT_STEPS) ? 1024 * 1024 :
        action == SI_EXPORT_AS ? 12 : action == SI_LAYER_THUMBNAIL ? 256 : 128 * 1024 * 1024 + 242;
    if (length > limit) {
        jclass error = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (error) (*env)->ThrowNew(env, error, "PhotoCraft input exceeds limit");
        return NULL;
    }
    jbyte *bytes = length ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (length && !bytes) return NULL;
    SiResult r = si_call((uint32_t)action, (uint64_t)id, (uint64_t)revision,
                         (const uint8_t *)bytes, (size_t)length);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = (*env)->NewByteArray(env, (jsize)r.len);
    if (output && r.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)r.len, (const jbyte *)r.data);
    if (r.buffer) (void)si_call(SI_RELEASE, r.buffer, 0, NULL, 0);
    if ((*env)->ExceptionCheck(env) || !output) {
        discard_created_session(action, &r);
        return NULL;
    }
    jclass result = (*env)->FindClass(env, "com/usesenko/app/images/core/PhotoCraftSession$Output");
    if (!result) {
        discard_created_session(action, &r);
        return NULL;
    }
    jmethodID constructor = (*env)->GetMethodID(env, result, "<init>", "(IIIJJ[B)V");
    if (!constructor) {
        discard_created_session(action, &r);
        return NULL;
    }
    jobject object = (*env)->NewObject(env, result, constructor, (jint)r.status, (jint)r.width,
                                     (jint)r.height, (jlong)r.session, (jlong)r.revision, output);
    if (!object || (*env)->ExceptionCheck(env)) {
        discard_created_session(action, &r);
        return NULL;
    }
    return object;
}
