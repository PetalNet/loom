// The engine is native code for 64-bit ARM Android. Everywhere else,
// including the web, there is none and the feature is hidden.
export "speech_platform_stub.dart"
    if (dart.library.io) "speech_platform_io.dart";
