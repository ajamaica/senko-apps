#include <jni.h>
#include <stdint.h>
#include "senko_terminal.h"

/* TerminalNative.kt's functions over senko_terminal.h. A handle is an StTerminal pointer; Kotlin
 * frees each one once (TerminalCore). */

/* A cell crosses as four ints, in StCell's order. */
_Static_assert(sizeof(StCell) == 4 * sizeof(jint), "StCell is four 32-bit values");

/* StState as TerminalNative.STATE_* indexes it. */
#define STATE_FIELDS 17

static void put_state(JNIEnv *env, jlongArray out, const StState *state) {
    if (!out || (*env)->GetArrayLength(env, out) < STATE_FIELDS) return;
    const jlong values[STATE_FIELDS] = {
        (jlong)state->version, (jlong)state->terminal, (jlong)state->source, (jlong)state->head_index,
        (jlong)state->generation, (jlong)state->view_epoch, (jlong)state->title_version,
        (jlong)state->cols, (jlong)state->rows, (jlong)state->scrollback, (jlong)state->cursor_row,
        (jlong)state->cursor_col, (jlong)state->content_end_row, (jlong)state->scroll_top,
        (jlong)state->scroll_bottom, (jlong)state->cursor_shape, (jlong)state->flags,
    };
    (*env)->SetLongArrayRegion(env, out, 0, STATE_FIELDS, values);
}

static void refuse(JNIEnv *env, const char *message) {
    jclass cls = (*env)->FindClass(env, "java/lang/IllegalArgumentException");
    if (cls) (*env)->ThrowNew(env, cls, message);
}

static uint32_t clamped(jint value) { return value < 0 ? 0 : (uint32_t)value; }

JNIEXPORT jlong JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_create(
    JNIEnv *env, jobject self, jint cols, jint rows, jint scrollback) {
    (void)env; (void)self;
    return (jlong)(intptr_t)st_new(clamped(cols), clamped(rows), clamped(scrollback));
}

JNIEXPORT void JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_free(
    JNIEnv *env, jobject self, jlong handle) {
    (void)env; (void)self;
    st_free((StTerminal *)(intptr_t)handle);
}

/* The bytes are read in place: nothing is copied and no JNI call is made while they are held. */
JNIEXPORT jint JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_feed(
    JNIEnv *env, jobject self, jlong handle, jbyteArray bytes, jint length) {
    (void)self;
    if (!bytes || length < 0 || length > (*env)->GetArrayLength(env, bytes)) {
        refuse(env, "Terminal output is outside its array");
        return 0;
    }
    if (length == 0) return (jint)st_feed((const StTerminal *)(intptr_t)handle, NULL, 0);
    void *held = (*env)->GetPrimitiveArrayCritical(env, bytes, NULL);
    if (!held) return 0;
    uint32_t flags = st_feed((const StTerminal *)(intptr_t)handle, (const uint8_t *)held, (size_t)length);
    (*env)->ReleasePrimitiveArrayCritical(env, bytes, held, JNI_ABORT);
    return (jint)flags;
}

JNIEXPORT void JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_resize(
    JNIEnv *env, jobject self, jlong handle, jint cols, jint rows) {
    (void)env; (void)self;
    st_resize((const StTerminal *)(intptr_t)handle, clamped(cols), clamped(rows));
}

JNIEXPORT void JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_state(
    JNIEnv *env, jobject self, jlong handle, jint screen, jlongArray out) {
    (void)self;
    StState state = {0};
    st_state((const StTerminal *)(intptr_t)handle, clamped(screen), &state);
    put_state(env, out, &state);
}

/* st_read_tail straight into `cells` (four ints a cell, `count` lines of `stride` cells). */
JNIEXPORT jint JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_readTail(
    JNIEnv *env, jobject self, jlong handle, jint screen, jint back, jint count, jint stride,
    jintArray cells, jlongArray out) {
    (void)self;
    if (!cells || back < 0 || count < 0 || stride < 0
        || (jlong)count * stride * 4 > (jlong)(*env)->GetArrayLength(env, cells)) {
        refuse(env, "Terminal lines do not fit their array");
        return 0;
    }
    StState state = {0};
    uint32_t widest = 0;
    void *held = (*env)->GetPrimitiveArrayCritical(env, cells, NULL);
    if (!held) return 0;
    widest = st_read_tail((const StTerminal *)(intptr_t)handle, (uint32_t)screen, (uint32_t)back,
                          (uint32_t)count, (uint32_t)stride, (StCell *)held, NULL, &state);
    (*env)->ReleasePrimitiveArrayCritical(env, cells, held, 0);
    put_state(env, out, &state);
    return (jint)widest;
}

/* A text the terminal hands over: null when `length` is 0. */
static jbyteArray text(JNIEnv *env, const uint8_t *bytes, size_t length) {
    if (length == 0) return NULL;
    jbyteArray out = (*env)->NewByteArray(env, (jsize)length);
    if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)length, (const jbyte *)bytes);
    return out;
}

JNIEXPORT jbyteArray JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_takeResponse(
    JNIEnv *env, jobject self, jlong handle) {
    (void)self;
    uint8_t bytes[64];
    return text(env, bytes, st_take_response((const StTerminal *)(intptr_t)handle, bytes, sizeof bytes));
}

/* The longest OSC 1337 payload (senko_terminal.h). */
#define LONGEST_TEXT 12288

JNIEXPORT jbyteArray JNICALL Java_com_usesenko_app_ui_terminal_emulator_TerminalNative_takeNote(
    JNIEnv *env, jobject self, jlong handle) {
    (void)self;
    uint8_t bytes[LONGEST_TEXT];
    return text(env, bytes, st_take_note((const StTerminal *)(intptr_t)handle, bytes, sizeof bytes));
}
