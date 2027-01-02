import "package:flutter/foundation.dart";
import "package:hooks_riverpod/misc.dart" show Override;
import "package:material_symbols_icons/symbols.dart";

import "../../../components/avatar.dart";
import "../../../shared/storage.dart";
import "../../auth/application/sign_in.dart";
import "../../openbubbles/application/network.dart" show localIMessageProvider;
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../session/application/account.dart";
import "../data/mock_session.dart";

/// The offline preview's session once someone starts it from sign-in. The app
/// starts again in a provider scope with [previewOverrides] for it.
///
/// Debug builds only: everything in lib that reaches the fixtures is behind
/// [kDebugMode], so release builds compile them out. tool/build_web.dart checks.
final preview = ValueNotifier<MockLoom?>(null);

/// What the offline preview and tests swap in: the fixture session, its
/// sign-in, address book and photos, and no device cache or local iMessage.
/// With [signedIn] off it starts at the sign-in screen, on [signIn].
List<Override> previewOverrides(
  MockLoom session, {
  bool signedIn = true,
  bool localApple = false,
  SignIn? signIn,
}) => [
  accountProvider.overrideWithBuild((_, _) => signedIn ? session : null),
  signInProvider.overrideWithValue(signIn ?? MockSignIn()),
  cacheStorageProvider.overrideWithValue(null),
  avatarArtProvider.overrideWithValue(const (
    photos: {
      "ines": "chelsea",
      "milo": "deep-field",
      "theo": "meadow",
      "june": "camera",
      "studio": "rocket",
      "sage": "coffee",
      "iris": "rocket",
      "darkroom": "camera",
      "weekenders": "meadow",
      "printroom": "coffee",
      "gear": "chelsea",
      "screenings": "deep-field",
    },
    element: {"theo"},
    icons: {
      "weather": Symbols.wb_sunny_rounded,
      "calendar": Symbols.calendar_month_rounded,
      "relay": Symbols.hub_rounded,
      "marquee": Symbols.movie_rounded,
      "courier": Symbols.local_shipping_rounded,
      "dispatch": Symbols.newspaper_rounded,
    },
  )),
  localIMessageProvider.overrideWithValue(localApple),
  savedAddressBookProvider.overrideWith((_, _) => session.addressBook),
  sharedPhotosProvider.overrideWith(
    (_, personId) => {
      for (final id in session.sharedPhotos(personId)) id: MockLoom.photos[id]!,
    },
  ),
];
