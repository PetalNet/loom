// Screens the web build downloads after the first one is up (#73): the
// first-paint module stays small, and each of these arrives as its own
// module. On every other platform they are part of the app as before.
import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart" show ValueListenable;
import "package:material_ui/material_ui.dart";

import "../components/deferred.dart";
import "../features/media/application/arrival.dart";
import "../features/media/presentation/lightbox.dart" deferred as lightbox;
import "../features/people/presentation/people_screens.dart" deferred as people;
import "../features/session/domain/session.dart";
import "../features/settings/presentation/route_settings_page.dart"
    deferred as route_settings;
import "../features/settings/presentation/settings_page.dart"
    deferred as settings;
import "../features/shares/application/actions.dart";
import "../features/shares/application/feed.dart";
import "../features/shares/presentation/share_viewer.dart" deferred as shares;
import "share_route.dart";
import "theme.dart";

export "../features/shares/application/actions.dart";

/// Settings and everything under it: accounts, devices, verification,
/// licenses.
final settingsLibrary = DeferredLibrary(settings.loadLibrary);

/// The photo and video viewer, with its video player.
final lightboxLibrary = DeferredLibrary(lightbox.loadLibrary);

/// The viewer of shared reels and posts.
final sharesLibrary = DeferredLibrary(shares.loadLibrary);

/// One chat's settings, with the alerts and reactions pages under it.
final chatSettingsLibrary = DeferredLibrary(route_settings.loadLibrary);

/// What is opened now and then from a person, a group or New chat: a
/// contact's details, networks and pictures, a room's settings, a new group.
final peopleLibrary = DeferredLibrary(people.loadLibrary);

/// Fetches every deferred screen in the background once the inbox is up, so
/// each is there by the time it is asked for. A failure here is silent: the
/// screen loads again when it is opened.
Future<void> warmScreens() => Future.wait([
  for (final DeferredLibrary library in [
    settingsLibrary,
    lightboxLibrary,
    sharesLibrary,
    chatSettingsLibrary,
    peopleLibrary,
  ])
    library.load().catchError((Object _) {}),
]);

/// The Settings screen, open at [initialPage] if given.
Widget settingsPage({String? initialPage}) => Deferred(
  library: settingsLibrary,
  builder: (_) => settings.SettingsPage(initialPage: initialPage),
);

Widget localApplePage() => Deferred(
  library: settingsLibrary,
  builder: (_) => settings.LocalIMessagePage(),
);

Widget continueApplePage(String sender, String recipient) => Deferred(
  library: settingsLibrary,
  builder: (_) => settings.DirectPage(sender: sender, recipient: recipient),
);

/// What is wrong with the networks that are down.
Widget bridgeDownPage() => Deferred(
  library: settingsLibrary,
  builder: (_) => settings.BridgeDownPage(),
);

/// Which of [person]'s networks share a timeline.
Widget combineNetworksPage(Contact person) => Deferred(
  library: chatSettingsLibrary,
  builder: (_) => route_settings.CombineNetworksPage(person: person),
);

/// The settings of [person]'s chats, open at the one in [selected].
Widget routeSettingsPage({required Contact person, required String selected}) =>
    Deferred(
      library: chatSettingsLibrary,
      builder: (_) =>
          route_settings.RouteSettingsPage(person: person, selected: selected),
    );

Widget _people(WidgetBuilder page) =>
    Deferred(library: peopleLibrary, builder: page);

/// The editor of [contact]'s details. Pops with false when they were taken
/// out of Loom.
Widget contactEditPage(Contact contact) =>
    _people((_) => people.ContactEditPage(contact: contact));

/// The networks and accounts that make up [contact].
Widget contactLinkPage(Contact contact) =>
    _people((_) => people.ContactLinkPage(contact: contact));

/// [contact]'s photo, to see and to change.
Widget contactPhotoPage(Contact contact) =>
    _people((_) => people.ContactMediaViewer.avatar(contact: contact));

/// [contact]'s banner, to see and to change.
Widget contactBannerPage(Contact contact) =>
    _people((_) => people.ContactMediaViewer.banner(contact: contact));

/// The settings of the Matrix room [room], called [name].
Widget roomSettingsPage({required String room, required String name}) =>
    _people((_) => people.RoomSettingsPage(room: room, name: name));

/// New group, which pops with the group it made.
Widget newGroupPage() => _people((_) => people.NewGroupPage());

/// Opens the photo viewer over [items] at [at]. Its page opens on the tap
/// whether or not the viewer has downloaded, so a second tap cannot open a
/// second one and a slow or failed download shows on the page.
Future<void> openLightbox(
  BuildContext c, {
  required List<Event> items,
  required Event at,
  required String Function(Event) sender,
  required Widget Function(Event) avatar,
  required Arrival Function(Event) arrival,
  required bool Function(Event) reacts,
  required bool Function(Event) replies,
  ValueChanged<Event>? onReply,
  ValueChanged<Event>? onReact,
}) => Navigator.of(c, rootNavigator: true).push(
  PageRouteBuilder<void>(
    // The viewer's swipe to close shows the page under it through its black.
    opaque: false,
    transitionDuration: c.motion,
    reverseTransitionDuration: c.motion,
    pageBuilder: (_, _, _) => Deferred(
      library: lightboxLibrary,
      dark: true,
      builder: (_) => lightbox.Lightbox(
        items: items,
        initial: math.max(0, items.indexWhere((e) => e.id == at.id)),
        sender: sender,
        avatar: avatar,
        arrival: arrival,
        reacts: reacts,
        replies: replies,
        onReply: onReply,
        onReact: onReact,
      ),
    ),
    transitionsBuilder: (_, a, _, child) =>
        FadeTransition(opacity: a, child: child),
  ),
);

/// Opens the share viewer at [initial], grown out of the card where [card]
/// says it is.
Future<void> openShareViewer(
  BuildContext c, {
  required ValueListenable<ShareFeed> feed,
  required String initial,
  required Rect? Function() card,
  required ShareCalls actions,
}) => Navigator.of(c, rootNavigator: true).push(
  ShareRoute(
    motion: c.motion,
    card: card,
    initial: initial,
    builder: (onCurrent) => Deferred(
      library: sharesLibrary,
      dark: true,
      builder: (_) => shares.ShareViewer(
        feed: feed,
        initial: initial,
        actions: actions,
        onCurrent: onCurrent,
      ),
    ),
  ),
);
