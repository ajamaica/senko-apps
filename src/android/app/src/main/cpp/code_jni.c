#include <jni.h>
#include <stdint.h>
#include "senko_code.h"

/* se_call refuses larger inputs; checked here before the JVM pins or copies the array. */
#define CODE_MAX_INPUT (64 * 1024 * 1024)

/* A Java-side failure after a successful SE_OPEN_PROJECT must not strand the project. */
static void discard_created_project(jint action, const SeResult *result) {
    if (action == SE_OPEN_PROJECT && result->status == SE_OK && result->project) {
        (void)se_call(SE_CLOSE_PROJECT, result->project, 0, NULL, 0);
    }
}

/* CodeNative.Output and its (IJJ[B)V constructor (status, project, revision, bytes), looked up
 * once and kept as a global ref. The constructor id is published last (release/acquire), so a
 * reader that sees it sees the class. */
static jclass result_type;
static jmethodID result_constructor;

static jmethodID result_class(JNIEnv *env) {
    jmethodID constructor = __atomic_load_n(&result_constructor, __ATOMIC_ACQUIRE);
    if (constructor) return constructor;
    jclass local = (*env)->FindClass(env, "com/usesenko/app/code/core/CodeNative$Output");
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

/* The JNI entry for CodeNative.call (Java: code/core/CodeNative.java, Phase 2). A null or empty
 * input reaches se_call as NULL with length 0. The input array is pinned or copied until se_call
 * returns. The output is copied into a new Java array, and the core's buffer is released on every
 * path, even when the JVM fails; then NULL is returned with any Java exception pending. */
JNIEXPORT jobject JNICALL
Java_com_usesenko_app_code_core_CodeNative_call(
    JNIEnv *env, jclass owner, jint action, jlong project, jlong revision, jbyteArray input) {
    (void)owner;
    /* Before se_call, so a JVM failure here never leaves a call applied with no answer. */
    jmethodID constructor = result_class(env);
    if (!constructor) return NULL;
    jsize length = input ? (*env)->GetArrayLength(env, input) : 0;
    if (length > CODE_MAX_INPUT) {
        jclass error = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
        if (error) (*env)->ThrowNew(env, error, "Code input exceeds limit");
        return NULL;
    }
    jbyte *bytes = length ? (*env)->GetByteArrayElements(env, input, NULL) : NULL;
    if (length && !bytes) return NULL;
    SeResult r = se_call((uint32_t)action, (uint64_t)project, (uint64_t)revision,
                         (const uint8_t *)bytes, (size_t)length);
    if (bytes) (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    jbyteArray output = r.len <= INT32_MAX ? (*env)->NewByteArray(env, (jsize)r.len) : NULL;
    if (output && r.len) (*env)->SetByteArrayRegion(env, output, 0, (jsize)r.len, (const jbyte *)r.data);
    if (r.buffer) (void)se_call(SE_RELEASE, r.buffer, 0, NULL, 0);
    if (!output || (*env)->ExceptionCheck(env)) {
        discard_created_project(action, &r);
        return NULL;
    }
    jobject object = (*env)->NewObject(env, __atomic_load_n(&result_type, __ATOMIC_ACQUIRE), constructor,
                                       (jint)r.status, (jlong)r.project, (jlong)r.revision, output);
    if (!object || (*env)->ExceptionCheck(env)) {
        discard_created_project(action, &r);
        return NULL;
    }
    return object;
}

/* The credential provider (senko_code.h, se_set_credential_provider). Kotlin registers it through
 * CodeNative.registerCredentialProvider; the engine then calls credential_trampoline on a job
 * thread, which calls the static CodeNative.credential(int kind, byte[] request) -> byte[] (null
 * for none). The answer is copied straight into the engine's out buffer and the Java array is
 * zeroed before it is let go; nothing here keeps or logs a copy. */
static JavaVM *credential_vm;
static jclass credential_owner;
static jmethodID credential_method;

/* Zeroes n bytes in a way the compiler cannot drop. */
static void wipe(void *p, size_t n) {
    volatile uint8_t *bytes = (volatile uint8_t *)p;
    while (n--) *bytes++ = 0;
}

static int32_t credential_trampoline(uint32_t kind, const uint8_t *request, size_t request_len,
                                     uint8_t *out, size_t out_cap, size_t *out_len) {
    *out_len = 0;
    jmethodID method = __atomic_load_n(&credential_method, __ATOMIC_ACQUIRE);
    JavaVM *vm = __atomic_load_n(&credential_vm, __ATOMIC_ACQUIRE);
    jclass owner = __atomic_load_n(&credential_owner, __ATOMIC_ACQUIRE);
    if (!method || !vm || !owner || request_len > INT32_MAX || out_cap > INT32_MAX) return 1;
    JNIEnv *env = NULL;
    int attached = 0;
    jint got = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
    if (got == JNI_EDETACHED) {
        if ((*vm)->AttachCurrentThreadAsDaemon(vm, &env, NULL) != JNI_OK) return 1;
        attached = 1;
    } else if (got != JNI_OK) {
        return 1;
    }
    int32_t status = 1;
    if ((*env)->PushLocalFrame(env, 4) == JNI_OK) {
        jbyteArray input = (*env)->NewByteArray(env, (jsize)request_len);
        if (input && request_len) {
            (*env)->SetByteArrayRegion(env, input, 0, (jsize)request_len, (const jbyte *)request);
        }
        jbyteArray answer = NULL;
        if (input && !(*env)->ExceptionCheck(env)) {
            answer = (jbyteArray)(*env)->CallStaticObjectMethod(env, owner, method, (jint)kind, input);
        }
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env); /* a throwing provider is "none"; its text is not kept */
        } else if (answer) {
            jsize length = (*env)->GetArrayLength(env, answer);
            jbyte *bytes = length > 0 ? (*env)->GetPrimitiveArrayCritical(env, answer, NULL) : NULL;
            if (bytes) {
                if ((size_t)length <= out_cap) {
                    for (jsize i = 0; i < length; i++) out[i] = (uint8_t)bytes[i];
                    *out_len = (size_t)length;
                    status = 0;
                }
                /* Zeroed in place; with mode 0 a copy is written back (zeroed) and freed. */
                wipe(bytes, (size_t)length);
                (*env)->ReleasePrimitiveArrayCritical(env, answer, bytes, 0);
            }
        }
        (*env)->PopLocalFrame(env, NULL);
    }
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    /* A job thread the JVM did not start leaves it again before it ends. */
    if (attached) (*vm)->DetachCurrentThread(vm);
    return status;
}

/* CodeNative.registerCredentialProvider: keeps the JavaVM, CodeNative and credential's method id
 * (published last, release/acquire), and registers the trampoline. True when registered. */
JNIEXPORT jboolean JNICALL
Java_com_usesenko_app_code_core_CodeNative_registerCredentialProvider(JNIEnv *env, jclass owner) {
    if (__atomic_load_n(&credential_method, __ATOMIC_ACQUIRE)) {
        se_set_credential_provider(credential_trampoline);
        return JNI_TRUE;
    }
    JavaVM *vm = NULL;
    if ((*env)->GetJavaVM(env, &vm) != JNI_OK || !vm) return JNI_FALSE;
    jmethodID method = (*env)->GetStaticMethodID(env, owner, "credential", "(I[B)[B");
    if (!method) return JNI_FALSE; /* NoSuchMethodError stays pending for the caller */
    jclass global = (jclass)(*env)->NewGlobalRef(env, owner);
    if (!global) return JNI_FALSE;
    jclass previous = NULL;
    if (!__atomic_compare_exchange_n(&credential_owner, &previous, global, 0, __ATOMIC_ACQ_REL,
                                     __ATOMIC_ACQUIRE)) {
        (*env)->DeleteGlobalRef(env, global); /* another thread got there first */
    }
    __atomic_store_n(&credential_vm, vm, __ATOMIC_RELEASE);
    __atomic_store_n(&credential_method, method, __ATOMIC_RELEASE);
    se_set_credential_provider(credential_trampoline);
    return JNI_TRUE;
}
