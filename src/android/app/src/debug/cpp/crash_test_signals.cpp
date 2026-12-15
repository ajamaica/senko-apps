// Debug builds only. Test support for the native crash handler's device tests
// (NativeCrashHandlerContractTest): Java cannot change what a signal does, and the tests need a
// process in which a signal was set to "ignore" before the crash handler is installed.
//
// When this library is loaded it reads two environment variables, each a comma-separated list of
// signal numbers, and sets each signal to "ignore": SENKO_CRASH_TEST_IGNORE in the simple form,
// SENKO_CRASH_TEST_IGNORE_EXTENDED as an extended-form action (the three-argument flag set) whose
// handler value is the "ignore" constant. It exports nothing else and is never loaded by the app.

#include <jni.h>

#include <signal.h>
#include <stdlib.h>
#include <string.h>

namespace {

void ignoreEach(const char* list, bool extended) {
    while (list != nullptr && *list != '\0') {
        char* end = nullptr;
        long number = strtol(list, &end, 10);
        if (end == list) break;
        if (number > 0 && number < NSIG) {
            struct sigaction action;
            memset(&action, 0, sizeof(action));
            action.sa_handler = SIG_IGN;
            sigemptyset(&action.sa_mask);
            action.sa_flags = extended ? SA_SIGINFO : 0;
            sigaction(static_cast<int>(number), &action, nullptr);
        }
        list = (*end == ',') ? end + 1 : end;
    }
}

}  // namespace

extern "C" JNIEXPORT jint JNI_OnLoad(JavaVM*, void*) {
    ignoreEach(getenv("SENKO_CRASH_TEST_IGNORE"), false);
    ignoreEach(getenv("SENKO_CRASH_TEST_IGNORE_EXTENDED"), true);
    return JNI_VERSION_1_6;
}
