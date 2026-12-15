// Native crash records for Senko on Android.
//
// One JNI entry point installs a handler for the fatal signals. When one arrives the handler
// leaves a short text record in the folder it was given and then hands the signal to whoever
// handled it before, so the system's own report and the usual process death still happen.
//
// Behaviour is specified in docs/cleanroom/android/native-crash-handler.md; the rule numbers in
// the comments below are that document's.

#include <jni.h>

#include <android/log.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>
#include <unwind.h>

#include <atomic>

namespace {

constexpr char kLogTag[] = "SenkoCrashHandler";

// Rule 3: a folder path of at most 511 bytes, plus the terminator. A longer one is refused.
constexpr size_t kFolderCapacity = 512;
// Rule 18: the summary is built in a fixed area of this size.
constexpr size_t kSummaryCapacity = 1600;
// Rule 15: room for a thread name (the kernel keeps at most 15 bytes) or "(unknown)".
constexpr size_t kThreadNameCapacity = 16;
// Rule 11: a record whose name is taken gets a number after the time, from 1 up to this.
constexpr unsigned kMaxSameSecond = 99;
// Rule 16: at most this many return addresses.
constexpr size_t kMaxFrames = 32;

struct HandledSignal {
    int number;
    const char* name;
};

// Rule 5: exactly these, installed in this order.
constexpr HandledSignal kHandledSignals[] = {
    {SIGSEGV, "SIGSEGV"}, {SIGABRT, "SIGABRT"}, {SIGBUS, "SIGBUS"},
    {SIGFPE, "SIGFPE"},   {SIGILL, "SIGILL"},   {SIGSYS, "SIGSYS"},
};
constexpr size_t kHandledCount = sizeof(kHandledSignals) / sizeof(kHandledSignals[0]);

// Written by install, read by the handler when a signal arrives.
char g_folder[kFolderCapacity] = {};
struct sigaction g_previous[kHandledCount] = {};
bool g_previous_saved[kHandledCount] = {};

// Rule 7: set by the call of the entry point that installed the handlers; later calls do nothing.
std::atomic<bool> g_installed{false};

// Rule 8: set by the first signal handled in the process and never cleared. Atomic so that two
// threads in the handler do not race on it formally; it is still read and then written as two
// steps (known bug 3).
std::atomic<int> g_handled_once{0};
static_assert(std::atomic<int>::is_always_lock_free, "the mark must be usable in a signal handler");

int slotFor(int signal_number) {
    for (size_t i = 0; i < kHandledCount; ++i) {
        if (kHandledSignals[i].number == signal_number) return static_cast<int>(i);
    }
    return -1;
}

// ---- Text building without allocation, locks or stdio ----

// Appends to a fixed area. Text that does not fit is dropped; the area always stays terminated.
class FixedText {
public:
    FixedText(char* area, size_t capacity) : area_(area), capacity_(capacity) {
        if (capacity_ > 0) area_[0] = '\0';
    }

    void text(const char* value) {
        while (*value != '\0') put(*value++);
    }

    // Bases 2 to 16. A 64-bit value has at most 20 digits in base 10 and 16 in base 16, which
    // is what this file uses; a smaller base would be cut at 24 digits.
    void unsignedNumber(uint64_t value, unsigned base = 10, unsigned min_digits = 1) {
        char digits[24];
        unsigned count = 0;
        do {
            digits[count++] = "0123456789abcdef"[value % base];
            value /= base;
        } while (value != 0 && count < sizeof(digits));
        for (unsigned pad = count; pad < min_digits; ++pad) put('0');
        while (count > 0) put(digits[--count]);
    }

    void signedNumber(int64_t value) {
        if (value < 0) {
            put('-');
            unsignedNumber(~static_cast<uint64_t>(value) + 1);
        } else {
            unsignedNumber(static_cast<uint64_t>(value));
        }
    }

    // A pointer the way the platform prints one: 0x, lower-case hex, no padding.
    void address(uintptr_t value) {
        text("0x");
        unsignedNumber(value, 16);
    }

    const char* data() const { return area_; }
    size_t length() const { return length_; }

private:
    void put(char c) {
        if (length_ + 1 >= capacity_) return;
        area_[length_++] = c;
        area_[length_] = '\0';
    }

    char* area_;
    size_t capacity_;
    size_t length_ = 0;
};

// A short write is continued from where it stopped. A write that fails or takes nothing ends the
// attempt and the rest is dropped.
void writeAll(int fd, const char* bytes, size_t count) {
    size_t done = 0;
    while (done < count) {
        ssize_t taken = write(fd, bytes + done, count - done);
        if (taken <= 0) return;
        done += static_cast<size_t>(taken);
    }
}

// Rule 15: the kernel's name of the thread the handler is running on, or "(unknown)".
//
// Asked of the kernel directly, which is one system call and so safe in a signal handler. It is
// the same name /proc/self/task/<tid>/comm shows: at most 15 bytes and a terminator.
void readThreadName(char* out, size_t capacity) {
    char kernel_name[16] = {};
    size_t length = 0;
    if (prctl(PR_GET_NAME, reinterpret_cast<unsigned long>(kernel_name), 0, 0, 0) == 0) {
        // Only the first line: nothing from a line feed or a zero byte on.
        while (length < sizeof(kernel_name) - 1 && length < capacity - 1 &&
               kernel_name[length] != '\0' && kernel_name[length] != '\n') {
            ++length;
        }
    }
    if (length == 0) {
        static const char kUnknown[] = "(unknown)";
        memcpy(out, kUnknown, sizeof(kUnknown));
        return;
    }
    memcpy(out, kernel_name, length);
    out[length] = '\0';
}

// ---- The stack walk (rule 16) ----

struct FrameList {
    uintptr_t addresses[kMaxFrames];
    size_t count;
};

_Unwind_Reason_Code collectFrame(struct _Unwind_Context* context, void* opaque) {
    auto* frames = static_cast<FrameList*>(opaque);
    if (frames->count >= kMaxFrames) return _URC_END_OF_STACK;
    uintptr_t address = static_cast<uintptr_t>(_Unwind_GetIP(context));
    if (address != 0) frames->addresses[frames->count++] = address;
    return _URC_NO_REASON;
}

void writeBacktrace(int fd) {
    FrameList frames;
    frames.count = 0;
    _Unwind_Backtrace(collectFrame, &frames);
    if (frames.count == 0) return;

    char area[kMaxFrames * 32 + 256];
    FixedText out(area, sizeof(area));
    out.text("\n");
    out.text("Backtrace (raw return addresses, innermost first; they need symbolising with "
             "ndk-stack or addr2line against the unstripped libraries):\n");
    for (size_t i = 0; i < frames.count; ++i) {
        out.text("  #");
        out.unsignedNumber(i, 10, 2);
        out.text(" ");
        out.address(frames.addresses[i]);
        out.text("\n");
    }
    writeAll(fd, out.data(), out.length());
}

// ---- Passing the signal on (rule 17) ----

void passSignalOn(int signal_number, siginfo_t* info, void* context) {
    int slot = slotFor(signal_number);
    if (slot >= 0 && g_previous_saved[slot]) {
        const struct sigaction& before = g_previous[slot];
        // Install never saves an ignored action; if one is here all the same, the signal is dropped.
        if (before.sa_handler == SIG_IGN) return;
        if ((before.sa_flags & SA_SIGINFO) != 0) {
            if (before.sa_sigaction != nullptr) {
                before.sa_sigaction(signal_number, info, context);
                return;
            }
        } else if (before.sa_handler != SIG_DFL && before.sa_handler != SIG_IGN) {
            before.sa_handler(signal_number);
            return;
        }
    }

    struct sigaction standard;
    memset(&standard, 0, sizeof(standard));
    standard.sa_handler = SIG_DFL;
    sigemptyset(&standard.sa_mask);
    standard.sa_flags = 0;
    sigaction(signal_number, &standard, nullptr);
    raise(signal_number);
}

// ---- The record ----

void appendTwoDigits(FixedText& out, int value) {
    out.unsignedNumber(static_cast<uint64_t>(value), 10, 2);
}

void appendDate(FixedText& out, const struct tm& when) {
    out.unsignedNumber(static_cast<uint64_t>(when.tm_year + 1900), 10, 4);
    out.text("-");
    appendTwoDigits(out, when.tm_mon + 1);
    out.text("-");
    appendTwoDigits(out, when.tm_mday);
}

void appendClock(FixedText& out, const struct tm& when, const char* separator) {
    appendTwoDigits(out, when.tm_hour);
    out.text(separator);
    appendTwoDigits(out, when.tm_min);
    out.text(separator);
    appendTwoDigits(out, when.tm_sec);
}

const char* sentLabel(int code) {
    if (code == SI_USER) return "SI_USER";
    if (code == SI_QUEUE) return "SI_QUEUE/abort()";
    return "SI_TKILL";
}

void buildSummary(FixedText& out, int signal_number, siginfo_t* info, const struct tm& when) {
    // Without details from the kernel the signal counts as sent, by pid 0 and uid 0.
    const int code = info != nullptr ? info->si_code : 0;
    // Rule 14 and known bug 6: only these three codes count as "sent".
    const bool sent = code == SI_USER || code == SI_QUEUE || code == SI_TKILL;
    const pid_t self = getpid();

    out.text("=== Senko Native Crash ===\n");

    out.text("Time: ");
    appendDate(out, when);
    out.text(" ");
    appendClock(out, when, ":");
    out.text("\n");

    out.text("Signal: ");
    out.signedNumber(signal_number);
    int slot = slotFor(signal_number);
    if (slot >= 0) {
        out.text(" (");
        out.text(kHandledSignals[slot].name);
        out.text(")");
    }
    out.text("\n");

    out.text("si_code: ");
    out.signedNumber(code);
    if (sent) {
        out.text(" (");
        out.text(sentLabel(code));
        out.text(")");
    }
    out.text("\n");

    if (sent) {
        // For a sent signal the address field holds the sender, so no address is printed.
        const pid_t sender = info != nullptr ? info->si_pid : 0;
        const uid_t sender_uid = info != nullptr ? info->si_uid : 0;
        out.text("Sent by: pid=");
        out.signedNumber(sender);
        out.text(" uid=");
        out.unsignedNumber(sender_uid);
        if (sender == self) out.text(" (this process itself)");
        out.text("\n");
        out.text("Fault addr: n/a (a sent signal has none, see the note below)\n");
    } else {
        // `info` is not null here: without details the code counts as 0, which is the sent form
        // above, so this branch is reached only with details from the kernel.
        out.text("Fault addr: ");
        out.address(reinterpret_cast<uintptr_t>(info->si_addr));
        out.text("\n");
    }

    char thread_name[kThreadNameCapacity];
    readThreadName(thread_name, sizeof(thread_name));
    out.text("PID: ");
    out.signedNumber(self);
    out.text("  TID: ");
    out.signedNumber(gettid());
    out.text("  Thread: ");
    out.text(thread_name);
    out.text("\n");

    out.text("\n");

    if (sent) {
        out.text(
            "Note: this signal was sent to the process, it was not caused by a memory fault, so\n"
            "there is no fault address. SIGABRT with si_code -1 from the process's own pid is the\n"
            "usual trace of abort() being called inside the process. The reason for the abort is\n"
            "not in this record: look in the device log (logcat) around the time above, and at\n"
            "the \"Abort message\" line of the system's tombstone.\n");
    }
    out.text(
        "The system also wrote a tombstone for this crash with the full, symbolised backtrace\n"
        "of every thread. Get it from /data/tombstones or from a bug report (adb bugreport).\n");
}

void onFatalSignal(int signal_number, siginfo_t* info, void* context) {
    const int saved_errno = errno;

    // Rule 8. Checked and then set, as two steps (known bug 3).
    if (g_handled_once.load(std::memory_order_relaxed) != 0) {
        passSignalOn(signal_number, info, context);
        return;
    }
    g_handled_once.store(1, std::memory_order_relaxed);

    // Rule 9.
    if (g_folder[0] == '\0') {
        errno = saved_errno;
        passSignalOn(signal_number, info, context);
        return;
    }

    // Rule 10: one reading of the clock names the file and fills the Time line.
    //
    // The conversion to local time is a deliberate exception to "only async-signal-safe work":
    // the record's name and its Time line have to be in the process's local time, and the C
    // library offers no signal-safe way to get it. The first conversion in a process may load
    // the time zone, which can open a file, take a lock or allocate (known bug 10). Nothing is
    // done at install time to get ahead of that.
    time_t now = time(nullptr);
    struct tm when;
    memset(&when, 0, sizeof(when));
    localtime_r(&now, &when);

    // Rules 11 and 12. A record is never written over another: when the name of this second
    // is taken (another process of the app, or a fast restart) a number follows the time.
    char path[kFolderCapacity + 64];
    int fd = -1;
    for (unsigned number = 0; number <= kMaxSameSecond; ++number) {
        FixedText name(path, sizeof(path));
        name.text(g_folder);
        name.text("/native-crash-");
        appendDate(name, when);
        name.text("_");
        appendClock(name, when, "-");
        if (number > 0) {
            name.text("-");
            name.unsignedNumber(number);
        }
        name.text(".log");
        fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
        if (fd >= 0 || errno != EEXIST) break;
    }
    if (fd < 0) {
        errno = saved_errno;
        passSignalOn(signal_number, info, context);
        return;
    }

    char summary_area[kSummaryCapacity];
    FixedText summary(summary_area, sizeof(summary_area));
    buildSummary(summary, signal_number, info, when);
    writeAll(fd, summary.data(), summary.length());

    // Rule 16: the stack walk is the other step that is not async-signal-safe (the first is the
    // local-time conversion above), so it comes only after the whole summary has been handed to
    // the file: if the unwinder faults or hangs, the summary is already there.
    writeBacktrace(fd);
    close(fd);

    errno = saved_errno;
    passSignalOn(signal_number, info, context);
}

}  // namespace

extern "C" JNIEXPORT void JNICALL
Java_com_usesenko_app_crash_NativeCrashHandler_nativeInstall(JNIEnv* env, jobject, jstring directory) {
    // Rule 2.
    if (directory == nullptr) return;
    // Rule 7: installing again would save this library's own handler as the one to pass signals
    // on to, and the folder is not replaced either. The first install stands.
    if (g_installed.load(std::memory_order_acquire)) return;
    const char* bytes = env->GetStringUTFChars(directory, nullptr);
    if (bytes == nullptr) return;

    // Rule 3: a path that does not fit is refused whole. A cut path would name another folder.
    size_t length = strlen(bytes);
    if (length > kFolderCapacity - 1) {
        env->ReleaseStringUTFChars(directory, bytes);
        __android_log_print(ANDROID_LOG_ERROR, kLogTag,
                            "Native crash handler not installed: the folder path is %zu bytes, the limit is %zu",
                            length, kFolderCapacity - 1);
        return;
    }
    memcpy(g_folder, bytes, length);
    g_folder[length] = '\0';
    env->ReleaseStringUTFChars(directory, bytes);

    // Rule 4: this level only, and the outcome does not matter.
    mkdir(g_folder, 0755);

    // Rule 5.
    for (size_t i = 0; i < kHandledCount; ++i) {
        // A signal that is being ignored stays ignored: no handler, so no record and no death.
        // The kernel reads "ignore" from the handler value whatever the form of the action.
        struct sigaction current;
        memset(&current, 0, sizeof(current));
        if (sigaction(kHandledSignals[i].number, nullptr, &current) == 0 && current.sa_handler == SIG_IGN) {
            continue;
        }

        struct sigaction action;
        memset(&action, 0, sizeof(action));
        action.sa_sigaction = onFatalSignal;
        action.sa_flags = SA_SIGINFO | SA_ONSTACK;
        sigemptyset(&action.sa_mask);

        // Between the call below and the two assignments after it the handler is live but the
        // action it replaced is not saved yet; a signal in that window is passed on by the
        // default action (rule 17, case 3) or to what an earlier install saved.
        struct sigaction before;
        memset(&before, 0, sizeof(before));
        if (sigaction(kHandledSignals[i].number, &action, &before) == 0) {
            g_previous[i] = before;
            g_previous_saved[i] = true;
        }
    }

    g_installed.store(true, std::memory_order_release);

    // Rule 6.
    __android_log_print(ANDROID_LOG_INFO, kLogTag, "Native crash handler installed, records go to %s",
                        g_folder);
}
