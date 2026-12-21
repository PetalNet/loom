import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;

// OpenPigeon's MadridExtensionService advertises both of these identifiers.
// They identify a payload format, never a trusted service or executable URL.
const _bundle =
    "com.apple.messages.MSMessageExtensionBalloonPlugin:EWFNLB79LQ:com.gamerdelights.gamepigeon.ext";

/// Preserve only bounded, inert session data. Do not open the URL, request
/// a preview, decode embedded images or launch an extension on receipt.
Map<String, Object?>? gameInvite(native.ExtensionApp? app) {
  if (app == null || app.appId != 1124197642 || app.bundleId != _bundle) {
    return null;
  }
  final balloon = app.balloon;
  if (balloon == null ||
      balloon.url.isEmpty ||
      balloon.url.length > 8192 ||
      (balloon.session?.length ?? 0) > 128) {
    return null;
  }
  return {
    "session": balloon.session,
    "url": balloon.url,
    "isLive": balloon.isLive,
  };
}
