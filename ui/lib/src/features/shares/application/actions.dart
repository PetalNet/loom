// What the share viewer asks of the chat it was opened from.
import "package:material_ui/material_ui.dart";

import "../../session/domain/session.dart";

class ShareCalls {
  const new({
    required this.sender,
    required this.canSend,
    required this.send,
    required this.replies,
    required this.reply,
    required this.quick,
    required this.react,
    required this.older,
  });

  /// Who sent it here, "you" for your own.
  final String Function(Event) sender;
  final bool Function(Event) canSend;

  /// Loom's forward picker, over the given context.
  final void Function(BuildContext, Event) send;
  final bool Function(Event) replies;

  /// Starts a reply in the chat's own composer.
  final ValueChanged<Event> reply;

  /// The emoji on the reply bar; none where the network takes none.
  final List<String> Function(Event) quick;
  final void Function(Event, String) react;

  /// Loads older history.
  final VoidCallback older;
}
