#include <jni.h>
#include "senko_decks.h"

JNIEXPORT jobject JNICALL Java_com_usesenko_app_decks_NativeDecks_call(
    JNIEnv *env, jobject self, jint action, jlong session, jlong revision, jbyteArray input) {
    (void)self;
    jsize size = (*env)->GetArrayLength(env, input);
    if (size > 128 * 1024 * 1024 + 2050) {
        jclass error = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (error) (*env)->ThrowNew(env, error, "Presentation input exceeds 128 MiB.");
        return NULL;
    }
    jbyte *bytes = size ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (size && !bytes) return NULL;
    SdResult result = sd_call((uint32_t)action, (uint64_t)session, (uint64_t)revision, (uint8_t *)bytes, (size_t)size);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = (*env)->NewByteArray(env, (jsize)result.len);
    if (output && result.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)result.len, (const jbyte *)result.data);
    /* Rust memory is released even when Java allocation or the copy fails. */
    if (result.buffer) sd_call(SD_RELEASE, result.buffer, 0, NULL, 0);
    if ((*env)->ExceptionCheck(env)) {
        if ((action == SD_PREPARE || action == SD_IMPORT_MEDIA || action == SD_NATIVE_TEXT)) sd_call(SD_CANCEL, (uint64_t)session, 0, NULL, 0);
        if (action == SD_CREATE || action == SD_OPEN) {
            if (result.session) sd_call(SD_CLOSE, result.session, 0, NULL, 0);
        }
        return NULL;
    }
    jclass cls = (*env)->FindClass(env, "com/usesenko/app/decks/DeckReply");
    jmethodID constructor = cls ? (*env)->GetMethodID(env, cls, "<init>", "(IJJ[B)V") : NULL;
    jobject reply = constructor ? (*env)->NewObject(env, cls, constructor, (jint)result.status, (jlong)result.session, (jlong)result.revision, output) : NULL;
    if (!reply && (action == SD_CREATE || action == SD_OPEN) && result.session) sd_call(SD_CLOSE, result.session, 0, NULL, 0);
    if (!reply && (action == SD_PREPARE || action == SD_IMPORT_MEDIA || action == SD_NATIVE_TEXT)) sd_call(SD_CANCEL, (uint64_t)session, 0, NULL, 0);
    return reply;
}
