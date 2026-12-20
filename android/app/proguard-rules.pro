# Keep the youtubedl-android API used through JNI/reflection (Python zip
# extraction, QuickJS bindings, yt-dlp updater).
-keep class com.yausername.** { *; }
-dontwarn com.yausername.**

# youtubedl-android unpacks its bundled Python/QuickJS zip with
# commons-compress, which instantiates extra fields by class name. R8 would
# otherwise strip/merge them and extraction crashes on startup.
-keep class org.apache.commons.compress.** { *; }
-dontwarn org.apache.commons.compress.**
