# Unpacks the download engine
-keep class org.apache.commons.compress.** { *; }
-dontwarn org.apache.commons.compress.**

# Google's document scanner, QR scanner and text reader find their parts by name
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google.firebase.components.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }
