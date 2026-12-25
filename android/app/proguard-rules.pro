# Flutter plugin registry entry point invoked reflectively by GeneratedPluginRegister.
# Flutter's embedding AAR and plugin AARs bundle their own consumer ProGuard rules.
-keep class io.flutter.plugins.GeneratedPluginRegistrant {
    public static void registerWith(io.flutter.embedding.engine.FlutterEngine);
}

# Portfolio Pulse Android component entry points (manifest-declared & WorkManager-instantiated).
# Only entry-point constructors are kept so internal helpers, crypto, and validation classes
# remain eligible for R8 shrinking and obfuscation.
-keep class com.portfoliopulse.portfolio_pulse.MainActivity {
    public <init>();
}
-keep class com.portfoliopulse.portfolio_pulse.PortfolioPulseWidgetProvider {
    public <init>();
}
-keep class com.portfoliopulse.portfolio_pulse.PortfolioPulseBackgroundWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

# Flutter optional deferred Play Core references
-dontwarn com.google.android.play.core.**

# Flutter Secure Storage / Tink (targeted protobuf reflection keep; Tink AAR supplies core rules)
-keepclassmembers class * extends com.google.crypto.tink.shaded.protobuf.GeneratedMessageLite {
    <fields>;
}
-dontwarn com.google.crypto.tink.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**

# Apache PDFBox-Android (text extraction only):
# Keep only reflective SecurityHandler constructors instantiated via SecurityHandlerFactory
# (e.g. StandardSecurityHandler for owner-password-protected broker PDFs) so R8 can shrink
# and obfuscate unused rendering, AcroForm, signing, and font-subsetting code.
-keep class * extends com.tom_roush.pdfbox.pdmodel.encryption.SecurityHandler {
    public <init>(...);
}
-dontwarn com.tom_roush.pdfbox.filter.JPXFilter
-dontwarn com.gemalto.jp2.**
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
