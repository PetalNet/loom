# Crash reports (#96) are read without R8's mapping file, so Loom's own
# classes keep their names and every class its file and line numbers.
-keepnames class dev.petalnet.** { *; }
-keepnames class dev.petalcat.** { *; }
-keepattributes SourceFile,LineNumberTable
