#include <jni.h>
#include <stdlib.h>

/* One load hook for senko_core_jni: cap the shared Images/Videos lazy Rayon pool.
 * Never rebuild a global pool if an engine has initialized it already. */
JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)vm;
    (void)reserved;
#ifdef __ANDROID__
    if (setenv("RAYON_NUM_THREADS", "4", 1) != 0) return JNI_ERR;
#endif
    return JNI_VERSION_1_6;
}
