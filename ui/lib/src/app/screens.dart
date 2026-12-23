// Screens the web build downloads after the first one is up (#73): the
// first-paint module stays small, and each of these arrives as its own
// module. On every other platform they are part of the app as before.
import "dart:async";

import "package:material_ui/material_ui.dart";

import "../components/deferred.dart";
import "../features/media/presentation/lightbox.dart" deferred as lightbox;
import "../features/session/domain/session.dart";
import "../features/settings/presentation/settings_page.dart"
    deferred as settings;

/// Settings and everything under it: accounts, devices, verification,
/// licenses.
final settingsLibrary = DeferredLibrary(settings.loadLibrary);

/// The photo and video viewer, with its video player.
final lightboxLibrary = DeferredLibrary(lightbox.loadLibrary);

/// Fetches every deferred screen in the background once the inbox is up, so
/// each is there by the time it is asked for. A failure here is silent: the
/// screen loads again when it is opened.
void warmScreens() {
  for (final library in [settingsLibrary, lightboxLibrary]) {
    unawaited(library.load().catchError((Object _) {}));
  }
}

/// The Settings screen, open at [initialPage] if given.
Widget settingsPage({required LoomSession session, String? initialPage}) =>
    Deferred(
      library: settingsLibrary,
      builder: (_) =>
          settings.SettingsPage(session: session, initialPage: initialPage),
    );

/// Opens the photo viewer over [items] at [at]. See `Lightbox.open`.
Future<void> openLightbox(
  BuildContext c, {
  required LoomSession session,
  required List<Event> items,
  required Event at,
  required String Function(Event) sender,
  required Widget Function(Event) avatar,
  required Network Function(Event) network,
  required bool Function(Event) reacts,
  required ValueChanged<Event> onReply,
  required ValueChanged<Event> onReact,
}) async {
  try {
    await lightboxLibrary.load();
  } on Object catch (e) {
    // The next tap downloads it again.
    debugPrint("Could not load the photo viewer: $e");
    return;
  }
  if (!c.mounted) return;
  await lightbox.Lightbox.open(
    c,
    session: session,
    items: items,
    at: at,
    sender: sender,
    avatar: avatar,
    network: network,
    reacts: reacts,
    onReply: onReply,
    onReact: onReact,
  );
}
