// JNI bridge between JiebaEngine (Kotlin) and the vendored cppjieba headers.
// Behaviour is specified in docs/cleanroom/android/jieba-bridge.md.
//
// One dictionary and one model are loaded per process by nativeInit and stay
// until the process ends. The three text entry points cut a string with them.
// A single mutex lets one call at a time into cppjieba.

#include <jni.h>

#include <android/log.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <exception>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

#include "cppjieba/DictTrie.hpp"
#include "cppjieba/HMMModel.hpp"
#include "cppjieba/MixSegment.hpp"
#include "cppjieba/QuerySegment.hpp"

namespace {

constexpr char kLogTag[] = "JiebaJNI";
constexpr char kDictionaryFile[] = "jieba.dict.utf8";
constexpr char kModelFile[] = "hmm_model.utf8";

#define LOG_INFO(...) __android_log_print(ANDROID_LOG_INFO, kLogTag, __VA_ARGS__)
#define LOG_ERROR(...) __android_log_print(ANDROID_LOG_ERROR, kLogTag, __VA_ARGS__)

// Everything a text call needs. The segmenters borrow the dictionary and the
// model, so the members are declared in the order they must be built.
struct Segmentation {
    cppjieba::DictTrie dictionary;
    cppjieba::HMMModel model;
    cppjieba::MixSegment exact;
    cppjieba::QuerySegment search;

    Segmentation(const std::string& dictionaryPath, const std::string& modelPath)
        : dictionary(dictionaryPath),
          model(modelPath),
          exact(&dictionary, &model),
          search(&dictionary, &model) {}
};

std::mutex gGate;
std::unique_ptr<Segmentation> gLoaded;  // guarded by gGate

// The string's modified UTF-8 bytes, all of them. A null string, or one whose
// bytes the runtime will not hand over, reads as empty.
std::string bytesOf(JNIEnv* env, jstring value) {
    if (value == nullptr) return std::string();
    const char* chars = env->GetStringUTFChars(value, nullptr);
    if (chars == nullptr) return std::string();
    std::string bytes(chars, static_cast<size_t>(env->GetStringUTFLength(value)));
    env->ReleaseStringUTFChars(value, chars);
    return bytes;
}

// The folder must not be empty: nativeInit refuses an empty one before this.
std::string fileIn(const std::string& folder, const char* name) {
    std::string path = folder;
    if (path.back() != '/') path += '/';
    path += name;
    return path;
}

// Whether the path names a regular file that can be opened for reading and holds at least one
// byte. cppjieba ends the process when it is handed a file that is missing, cannot be opened or
// is empty, so nativeInit asks this first. What the bytes are is not looked at here.
bool readableAndNotEmpty(const std::string& path) {
    const int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    struct stat info;
    char first;
    const bool usable = fstat(fd, &info) == 0 && S_ISREG(info.st_mode) && info.st_size > 0 &&
                        read(fd, &first, 1) == 1;
    close(fd);
    return usable;
}

// A new String[] holding the given elements; null (with the runtime's
// exception pending) when the runtime cannot make it.
jobjectArray toJavaArray(JNIEnv* env, const std::vector<std::string>& elements) {
    jclass stringClass = env->FindClass("java/lang/String");
    if (stringClass == nullptr) return nullptr;
    jobjectArray array =
        env->NewObjectArray(static_cast<jsize>(elements.size()), stringClass, nullptr);
    env->DeleteLocalRef(stringClass);
    if (array == nullptr) return nullptr;
    for (size_t i = 0; i < elements.size(); ++i) {
        jstring element = env->NewStringUTF(elements[i].c_str());
        if (element == nullptr) return nullptr;
        env->SetObjectArrayElement(array, static_cast<jsize>(i), element);
        env->DeleteLocalRef(element);
    }
    return array;
}

enum class Mode { Exact, Search, Tagged };

// Cuts the text while holding the gate. When nothing is loaded yet it logs
// that and leaves the result empty.
void cut(JNIEnv* env, jstring text, Mode mode, const char* entryPoint,
         std::vector<std::string>& out) {
    std::lock_guard<std::mutex> turn(gGate);
    if (!gLoaded) {
        LOG_ERROR("%s called before a dictionary was loaded", entryPoint);
        return;
    }
    const std::string sentence = bytesOf(env, text);
    if (sentence.empty()) return;

    switch (mode) {
        case Mode::Exact:
            gLoaded->exact.Cut(sentence, out, true);
            break;
        case Mode::Search:
            gLoaded->search.Cut(sentence, out, true);
            break;
        case Mode::Tagged: {
            std::vector<std::pair<std::string, std::string>> pairs;
            gLoaded->exact.Tag(sentence, pairs);
            out.reserve(pairs.size() * 2);
            for (auto& pair : pairs) {
                out.push_back(std::move(pair.first));
                out.push_back(std::move(pair.second));
            }
            break;
        }
    }
}

jobjectArray answer(JNIEnv* env, jstring text, Mode mode, const char* entryPoint) {
    std::vector<std::string> words;
    try {
        cut(env, text, mode, entryPoint, words);
    } catch (const std::exception& failure) {
        LOG_ERROR("%s failed: %s", entryPoint, failure.what());
        words.clear();
    } catch (...) {
        LOG_ERROR("%s failed", entryPoint);
        words.clear();
    }
    // If the runtime raised an exception while handing over the text, make no
    // further JNI calls; Java sees that exception whatever is returned.
    if (env->ExceptionCheck()) return nullptr;
    return toJavaArray(env, words);
}

}  // namespace

extern "C" {

JNIEXPORT jboolean JNICALL
Java_com_usesenko_app_shared_JiebaEngine_nativeInit(JNIEnv* env, jobject, jstring dictDir) {
    try {
        std::lock_guard<std::mutex> turn(gGate);
        if (gLoaded) return JNI_TRUE;

        const std::string folder = bytesOf(env, dictDir);
        if (folder.empty()) {
            LOG_ERROR("nativeInit: no dictionary folder given");
            return JNI_FALSE;
        }

        // The log names the file only, never the folder it was looked for in.
        const std::string dictionaryPath = fileIn(folder, kDictionaryFile);
        const std::string modelPath = fileIn(folder, kModelFile);
        if (!readableAndNotEmpty(dictionaryPath)) {
            LOG_ERROR("nativeInit: %s is missing, unreadable or empty", kDictionaryFile);
            return JNI_FALSE;
        }
        if (!readableAndNotEmpty(modelPath)) {
            LOG_ERROR("nativeInit: %s is missing, unreadable or empty", kModelFile);
            return JNI_FALSE;
        }

        // Both files are there and readable. cppjieba still aborts the process itself when
        // what they hold is not in its format.
        gLoaded = std::make_unique<Segmentation>(dictionaryPath, modelPath);
        LOG_INFO("dictionary and model loaded from %s", folder.c_str());
        return JNI_TRUE;
    } catch (const std::exception& failure) {
        LOG_ERROR("nativeInit failed: %s", failure.what());
    } catch (...) {
        LOG_ERROR("nativeInit failed");
    }
    return JNI_FALSE;
}

JNIEXPORT jobjectArray JNICALL
Java_com_usesenko_app_shared_JiebaEngine_nativeSegment(JNIEnv* env, jobject, jstring text) {
    return answer(env, text, Mode::Exact, "nativeSegment");
}

JNIEXPORT jobjectArray JNICALL
Java_com_usesenko_app_shared_JiebaEngine_nativeSegmentForSearch(JNIEnv* env, jobject,
                                                                jstring text) {
    return answer(env, text, Mode::Search, "nativeSegmentForSearch");
}

JNIEXPORT jobjectArray JNICALL
Java_com_usesenko_app_shared_JiebaEngine_nativePosTag(JNIEnv* env, jobject, jstring text) {
    return answer(env, text, Mode::Tagged, "nativePosTag");
}

}  // extern "C"
