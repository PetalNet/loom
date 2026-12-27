import "package:hooks_riverpod/hooks_riverpod.dart";

import "tab_icon_stub.dart" if (dart.library.js_interop) "tab_icon_web.dart";

/// Puts the unread dot on the browser tab's icon, or takes it off.
typedef TabIcon = void Function({required bool unread});

/// Null off the web, where there is no tab.
final tabIconProvider = Provider<TabIcon?>((_) => showTabUnread);
