# Keep optional codec references inside Apache Commons Compress from failing R8
-dontwarn org.apache.commons.compress.**
-dontwarn com.github.luben.zstd.**
-dontwarn org.tukaani.xz.**
-dontwarn org.brotli.**
-dontwarn javax.naming.**

# Keep Android service / plugin / Shizuku UserService classes referenced from AndroidManifest.xml or reflection
-keep class io.github.kailian5922.agy_go.** { *; }
-keep class rikka.shizuku.** { *; }
-keep class org.lsposed.hiddenapibypass.** { *; }
-dontwarn rikka.shizuku.**
-dontwarn org.lsposed.hiddenapibypass.**
