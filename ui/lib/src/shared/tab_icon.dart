import "dart:ui";

import "package:hooks_riverpod/hooks_riverpod.dart";

import "tab_icon_stub.dart" if (dart.library.js_interop) "tab_icon_web.dart";

/// Puts the unread dot on the browser tab's icon, or takes it off. The dot is
/// [light] or [dark] as the browser's own colour scheme is, which is what its
/// tab strip follows.
typedef TabIcon = void Function({
  required bool unread,
  required Color light,
  required Color dark,
});

/// Null off the web, where there is no tab.
final tabIconProvider = Provider<TabIcon?>((_) => showTabUnread);
