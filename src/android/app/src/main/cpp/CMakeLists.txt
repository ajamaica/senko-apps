cmake_minimum_required(VERSION 3.22.1)
project(senko_native CXX C)


# T283: NDK signal handler for native crashes (SIGSEGV/SIGABRT/...).
# Separate library so loadLibrary() can pull it in independently of
# the runtime — the crash handler must be installed before any other
# native lib has a chance to fault.
add_library(senko_crash_handler SHARED crash_handler.cpp)

# [T-android-text-segmenter] CppJieba JNI bridge for TextSegmenter's Chinese
# path. cppjieba is header-only (no static lib to build); this version vendors
# limonp inline, so a single include root (cppjieba/include) is all it needs.
# Headers are included as "cppjieba/<Name>.hpp", so we add the parent dir.
add_library(jieba_jni SHARED jieba_jni.cpp)
target_include_directories(jieba_jni PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../shared/vendor/cppjieba/include
)

# Debug builds only: test support for the crash handler's device tests, which need a process
# that had a signal set to "ignore" before the handler was installed. Never loaded by the app.
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    add_library(senko_crash_test_signals SHARED ../../debug/cpp/crash_test_signals.cpp)
endif()

find_library(log-lib log)
target_link_libraries(senko_crash_handler ${log-lib})
target_link_libraries(jieba_jni ${log-lib})

# core_jni.c, videos_jni.c, sheets_jni.c, docs_jni.c, decks_jni.c and Images' photocraft_jni.c
# (beside PhotoCraftSession.java)
# are linked into libsenko_core_jni.so with Senko's Rust core by deps/build_senko_core_android.sh
# (Gradle's buildCoreNative task), not here.
