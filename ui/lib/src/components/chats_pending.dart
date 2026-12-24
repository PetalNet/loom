import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "empty_state.dart";
import "knot_loader.dart";

/// Shown in place of anything listed from the chats while there are none to
/// list it from: they are still loading, or could not be.
class ChatsPending extends StatelessWidget {
  const new(this.chats, {super.key});
  final AsyncValue<void> chats;

  @override
  Widget build(BuildContext context) => chats.hasError
      ? const EmptyState(
          Symbols.error_rounded,
          "Can't load your chats",
          "Check the connection; Loom retries on its own.",
        )
      : const KnotLoader();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<AsyncValue<void>>("chats", chats));
  }
}
