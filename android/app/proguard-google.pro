# Google Sign-In / Play Services keep rules (included in standard builds only; omitted in -Pfoss=true builds)
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**
