# Flutter wrapper and engine rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep Beside native Activity, ForegroundService, and NetworkLocksController
-keep class com.beside.app.** { *; }

# Keep JNI / FFI methods used by flutter_rust_bridge
-keepclasseswithmembernames class * {
    native <methods>;
}

# Flutter Play Store deferred components (not used in standalone APK)
-dontwarn com.google.android.play.core.**

