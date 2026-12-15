# Tink references errorprone annotations that aren't shipped at runtime
-dontwarn com.google.errorprone.annotations.**

# [T-android-vad-jni-keep / GH#250] RealTimeCutVAD's C++ layer calls back into
# VADWrapper BY NAME through JNI (GetMethodID "onVoiceStart" / "onVoiceEnd" /
# "onVoiceDidContinue"). Those three are PRIVATE Java methods with no Java-side
# caller, so R8 sees them as dead and renames them — verified in the shipped
# 1.12 release dex, where they had become b()V / c()V / d()V and the `callback`
# field was removed outright. The native lookup then fails with
#
#   java.lang.NoSuchMethodError: no non-static method
#   "Lio/codeconcept/realtimecutvadlibrary/VADWrapper;.onVoiceStart()V"
#
# thrown from processAudio (a native method), which is exactly the reported
# crash: every release user who tapped the mic got "Voice detection failed"
# before any STT provider was even contacted.
#
# proguard-android-optimize.txt keeps `native` method DECLARATIONS and @Keep,
# but nothing protects an ordinary Java method that only native code invokes.
#
# Kept whole rather than member-scoped: the library is five classes, so the
# size cost is negligible, whereas a narrow rule that missed a member the
# native side also touches (the `vadInstance` handle, for one) would degrade
# into a subtler runtime failure.
#
# NOTE FOR VERIFICATION: debug builds don't minify, so this bug is invisible
# there. Any change here must be checked against an assembleRelease APK.
-keep class io.codeconcept.realtimecutvadlibrary.** { *; }

# JNI uses FindClass and the nested Output constructor by exact name/signature.
-keep class com.usesenko.app.images.core.PhotoCraftSession { *; }
-keep class com.usesenko.app.images.core.PhotoCraftSession$Output { *; }

# Senko's Rust core: cpp/sheets_jni.c and cpp/docs_jni.c find these by exact name and constructor signature
# ((IJJ[B)V), and the native method by its JNI name. Debug builds don't minify, so check any
# change here against an assembleRelease mapping.txt.
-keep class com.usesenko.app.office.sheets.core.SheetsNative { *; }
-keep class com.usesenko.app.office.sheets.core.SheetsNativeResult { *; }
-keep class com.usesenko.app.office.docs.core.DocsNative { *; }
-keep class com.usesenko.app.office.docs.core.DocsNativeResult { *; }
# cpp/code_jni.c: CodeNative.call and registerCredentialProvider by their JNI names, CodeNative.credential by
# name and (I[B)[B, and CodeNative$Output by name and (IJJ[B)V.
-keep class com.usesenko.app.code.core.CodeNative { *; }
-keep class com.usesenko.app.code.core.CodeNative$Output { *; }

# LiteRT-LM (on-device models) ships no consumer rules. Senko calls it by
# reflection (provider/local/LiteRtLm.kt) and its native code calls back into
# its Kotlin classes by name, so keep the package whole. kotlin-reflect is
# excluded on purpose (only its unused ToolSet API needs it).
-keep class com.google.ai.edge.litertlm.** { *; }
-dontwarn kotlin.reflect.full.**
-dontwarn kotlin.reflect.jvm.**

# PrivilegedBackend invokes this external SDK member by name. Keep the reflective
# boundary explicit rather than depending on optimizer string adaptation.
-keepclassmembers class rikka.shizuku.Shizuku {
    private static *** newProcess(java.lang.String[], java.lang.String[], java.lang.String);
}
