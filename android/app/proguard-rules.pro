# Flutter core
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Portfolio Pulse native widget, activity & WorkManager worker
-keep class com.portfoliopulse.portfolio_pulse.** { *; }

# Flutter optional deferred Play Core references
-dontwarn com.google.android.play.core.**

# Biometrics & Google Sign-In
-keep class androidx.biometric.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**

# Flutter Secure Storage / Tink
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**

# Apache PDFBox-Android (open-source PDF text extractor)
-keep class com.tom_roush.pdfbox.** { *; }
-dontwarn com.tom_roush.pdfbox.**
-dontwarn org.bouncycastle.**

# Targeted minimal AndroidX WorkManager, Room & Startup keep rules for AGP 9 R8 Full Mode.
# Preserves reflective constructors without disabling shrinking across all of WorkManager/Room.
-keep class * extends androidx.room.RoomDatabase {
    public <init>();
}
-keep class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}
-keep class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class * extends androidx.work.InputMerger {
    public <init>();
}
-keep class * extends androidx.startup.Initializer {
    public <init>();
}
-keep class androidx.work.WorkManagerInitializer {
    public <init>();
}
