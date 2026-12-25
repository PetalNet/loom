import "dart:async";

import "package:go_router/go_router.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../conversation/presentation/open_chat.dart" show roomInFront;

extension OpenSettings on BuildContext {
  void openSettings(Widget page) {
    if (GoRouter.maybeOf(this) case final router?) {
      final String? room = roomInFront(router);
      router.go(
        Uri(
          pathSegments: [
            "",
            if (room != null) ...["room", room],
            "settings",
          ],
        ).toString(),
      );
    } else {
      unawaited(openPage<void>(page));
    }
  }
}
