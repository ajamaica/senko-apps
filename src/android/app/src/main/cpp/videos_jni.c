#include <jni.h>
#include <stdint.h>
#include <string.h>
#include "senko_videos.h"

JNIEXPORT jlong JNICALL Java_com_usesenko_app_videos_NativeVideos_transfer(
    JNIEnv *env, jobject self, jint action, jlong token, jlong done, jlong total) {
    (void)env; (void)self;
    switch (action) {
    case 0: return (jlong)sv_transfer_new();
    case 1: sv_transfer_cancel((uint64_t)token); return 0;
    case 2: return (jlong)sv_transfer_done((uint64_t)token);
    case 3: return (jlong)sv_transfer_total((uint64_t)token);
    case 4: sv_transfer_release((uint64_t)token); return 0;
    case 5: return (jlong)sv_transfer_update((uint64_t)token,(uint64_t)done,(uint64_t)total);
    default: return 1;
    }
}

JNIEXPORT jobject JNICALL Java_com_usesenko_app_videos_NativeVideos_call(
    JNIEnv *env, jobject self, jint action, jlong session, jlong revision, jbyteArray input) {
    (void)self;
    jsize size = (*env)->GetArrayLength(env, input);
    if (size > 16 * 1024 * 1024) {
        jclass error = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (error) (*env)->ThrowNew(env, error, "Video input exceeds 16 MiB.");
        return NULL;
    }
    jbyte *bytes = size ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (size && !bytes) return NULL;
    SvResult result = sv_call((uint32_t)action, (uint64_t)session, (uint64_t)revision, (uint8_t *)bytes, (size_t)size);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = (*env)->NewByteArray(env, (jsize)result.len);
    if (output && result.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)result.len, (const jbyte *)result.data);
    /* Rust memory is released even when Java allocation or the copy fails. */
    if (result.buffer) sv_call(SV_RELEASE, result.buffer, 0, NULL, 0);
    if ((*env)->ExceptionCheck(env)) {
        if (action == SV_CREATE || action == SV_OPEN) {
            if (result.session) sv_call(SV_CLOSE, result.session, 0, NULL, 0);
        }
        return NULL;
    }
    jclass cls = (*env)->FindClass(env, "com/usesenko/app/videos/VideoReply");
    jmethodID constructor = cls ? (*env)->GetMethodID(env, cls, "<init>", "(IJJ[B)V") : NULL;
    jobject reply = constructor ? (*env)->NewObject(env, cls, constructor, (jint)result.status, (jlong)result.session, (jlong)result.revision, output) : NULL;
    if (!reply && (action == SV_CREATE || action == SV_OPEN) && result.session) sv_call(SV_CLOSE, result.session, 0, NULL, 0);
    return reply;
}

/* Playback. Buffers must be direct; the audio and status calls run on the audio thread and
 * never block. A bad buffer (not direct, too small, misaligned) answers -2. */
JNIEXPORT jint JNICALL Java_com_usesenko_app_videos_NativeVideos_playAudio(
    JNIEnv *env, jobject self, jlong player, jobject out, jint frames) {
    (void)self;
    float *samples = out ? (float *)(*env)->GetDirectBufferAddress(env, out) : NULL;
    jlong capacity = out ? (*env)->GetDirectBufferCapacity(env, out) : -1;
    if (!samples || ((uintptr_t)samples & 3) != 0 || frames <= 0
        || capacity < (jlong)frames * 2 * (jlong)sizeof(float)) return -2;
    return (jint)sv_play_audio((uint64_t)player, samples, (uint32_t)frames);
}

/* `at`: the frame the display shows now (its smoothed audible clock); < 0 for the playback clock. */
JNIEXPORT jint JNICALL Java_com_usesenko_app_videos_NativeVideos_playVideo(
    JNIEnv *env, jobject self, jlong player, jlong at, jobject out, jlongArray frame) {
    (void)self;
    uint8_t *pixels = out ? (uint8_t *)(*env)->GetDirectBufferAddress(env, out) : NULL;
    jlong capacity = out ? (*env)->GetDirectBufferCapacity(env, out) : -1;
    if (!pixels || capacity < 0 || !frame || (*env)->GetArrayLength(env, frame) < 1) return -2;
    int64_t index = -1;
    int32_t result = sv_play_video_at((uint64_t)player, (int64_t)at, pixels, (size_t)capacity, &index);
    if (result == 1) {
        jlong value = (jlong)index;
        (*env)->SetLongArrayRegion(env, frame, 0, 1, &value);
    }
    return (jint)result;
}

/* Writes SvPlayStatus as packed little-endian (48 bytes: u32 state, f32 progress, i64 ready_from,
 * i64 ready_to, i64 clock_frame, f32 render_rate, u32 width, u32 height, u32 max_edge). */
JNIEXPORT jint JNICALL Java_com_usesenko_app_videos_NativeVideos_playStatus(
    JNIEnv *env, jobject self, jlong player, jobject out) {
    (void)self;
    _Static_assert(sizeof(SvPlayStatus) == 48, "SvPlayStatus is 48 bytes");
    void *status = out ? (*env)->GetDirectBufferAddress(env, out) : NULL;
    jlong capacity = out ? (*env)->GetDirectBufferCapacity(env, out) : -1;
    if (!status || capacity < (jlong)sizeof(SvPlayStatus)) return -2;
    SvPlayStatus value;
    int32_t result = sv_play_status((uint64_t)player, &value);
    if (result == 0) memcpy(status, &value, sizeof value);
    return (jint)result;
}

JNIEXPORT void JNICALL Java_com_usesenko_app_videos_NativeVideos_playStop(
    JNIEnv *env, jobject self, jlong player) {
    (void)env; (void)self;
    sv_play_stop((uint64_t)player);
}

JNIEXPORT void JNICALL Java_com_usesenko_app_videos_NativeVideos_playClearCache(
    JNIEnv *env, jobject self) {
    (void)env; (void)self;
    sv_play_clear_cache();
}
