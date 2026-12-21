# JNA discovers native methods, fields and callback interfaces reflectively.
-keep class com.sun.jna.** { *; }
-keep class uniffi.rust_lib_bluebubbles.** { *; }
-keep interface uniffi.rust_lib_bluebubbles.** { *; }

# JNA's desktop AWT bridge is not used on Android. These exact optional types
# are absent from the Android SDK, as covered by JNA's Android FAQ.
# https://github.com/java-native-access/jna/blob/master/www/FrequentlyAskedQuestions.md
-dontwarn java.awt.Component
-dontwarn java.awt.GraphicsEnvironment
-dontwarn java.awt.HeadlessException
-dontwarn java.awt.Window
