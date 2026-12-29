# HishabFlow ProGuard / R8 Release Rules

# Preserve Flutter engine, native assets (sqlite3mc / ffi), and JNI bridges
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep JNI native asset bindings for sqlite3mc and cryptography plugins
-keepclassmembers class * {
    native <methods>;
}

# Google ML Kit & CameraX / MobileScanner rules
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-keep class dev.steenbakker.mobile_scanner.** { *; }

# Google Sign-In & Credential Manager
-keep class com.google.android.gms.auth.** { *; }
-keep class androidx.credentials.** { *; }

# Secure Storage & AndroidX Tink / Biometrics / Crypto
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-dontwarn com.google.crypto.tink.**

# Flutter deferred components optional Play Core references (unused by HishabFlow)
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
