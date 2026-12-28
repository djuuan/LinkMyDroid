# Keep LinkMyDroid protocol & Android entrypoints intact
-keep class io.github.djuuan.linkmydroid.** { *; }
-dontwarn org.bouncycastle.**
-dontwarn javax.naming.**
-dontwarn com.google.errorprone.annotations.**
