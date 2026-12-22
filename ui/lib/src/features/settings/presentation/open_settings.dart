import "dart:async";

import "package:go_router/go_router.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

extension OpenSettings on BuildContext {
  void openSettings(Widget page) {
    if (GoRouter.maybeOf(this) case final router?) {
      router.go("/settings");
    } else {
      unawaited(openPage<void>(page));
    }
  }
}
