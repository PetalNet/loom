import "dart:async";

import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/shell.dart" show SelectedSidebarChat;
import "../../../app/theme.dart";
import "../../inbox/application/inbox_rows.dart";
import "../../session/domain/session.dart";
import "conversation_page.dart";

/// What tells one person's screens from another's: a merged contact keeps its
/// rooms when its id changes, so the rooms count too.
Set<String> screenIds(Contact p) => {p.id, for (final r in p.routes) r.roomId};

/// Opens [p]'s chat, on [room] when given, from anywhere in the app.
///
/// A chat is only ever open once (#391). Opened again from a screen above it,
/// such as a network on the contact's own page, this returns to the chat
/// that is already there, so each step back leaves a screen for good.
///
/// With [replace] the chat that is showing gives way to this one instead of
/// staying underneath: for a chat that moved to a new room (#246), where
/// going back should not land on the room it left.
void openChat(
  BuildContext c,
  LoomSession session,
  Contact p, {
  String? room,
  bool replace = false,
}) {
  final scope = ProviderScope.containerOf(c, listen: false);
  if (GoRouter.maybeOf(c) case final router?) {
    final String target = room ?? p.routes.first.roomId;
    final List<String?> open = [
      for (final m in router.routerDelegate.currentConfiguration.matches)
        _roomAt(m.matchedLocation),
    ];
    final String? top = open.lastOrNull;
    final path = Uri(pathSegments: ["", "room", target]).toString();
    final Set<String> theirs = {...screenIds(p), target};
    if (top != null && theirs.contains(top)) {
      // This person's chat is under the pages above it: leave those, and
      // show the room asked for. `go` alone keeps the same page, with
      // whatever was opened on it still in front.
      _leavePagesAbove(c);
      if (top != target) router.go(path);
    } else if (top == null ||
        replace ||
        c.isWide ||
        open.any(theirs.contains)) {
      // No chat is open, or this person's is, or the window has one chat
      // pane beside the inbox: `go` shows the one chat.
      router.go(path);
    } else {
      // A phone with another chat open (a group whose member was tapped):
      // keep it to go back to.
      unawaited(router.push<void>(path));
    }
    return;
  }
  final String? showing = scope.read(selectedChatProvider)?.personId;
  // Phones select too, so widening the window keeps this chat open.
  scope.read(selectedChatProvider.notifier).open((
    personId: p.id,
    roomId: room,
  ));
  if (c.isWide) {
    if (showing == p.id) _leavePagesAbove(c);
    return;
  }
  unawaited(
    c.openPage<void>(
      Conversation(session: session, person: p, initialRoom: room),
      screen: Screen("chat", screenIds(p)),
    ),
  );
}

/// Closes the chat that is showing along with every page above it, such as
/// its details page, and returns to the inbox: for a chat this account has
/// just left. [c] is the page that asked.
void closeChat(BuildContext c) {
  final scope = ProviderScope.containerOf(c, listen: false);
  final root = Navigator.of(c, rootNavigator: true);
  final near = Navigator.of(c);
  final router = GoRouter.maybeOf(c);
  final sidebar = c.getInheritedWidgetOfExactType<SelectedSidebarChat>();
  scope.read(selectedChatProvider.notifier).open(null);
  if (near != root) {
    // Beside the chat, only the page that asked closes; in the chat's own
    // pane, everything opened on the chat does.
    sidebar == null ? near.popUntil((r) => r.isFirst) : near.pop();
  }
  if (router != null) {
    root.popUntil((r) => r.settings is Page || r.isFirst);
    router.go("/");
  } else if (near == root || sidebar == null) {
    root.popUntil((r) => r.isFirst);
  }
}

/// Closes what was opened on top of the chat that is showing, such as its
/// contact page: on the app's navigator, and on the chat pane's own in a wide
/// window. Pages opened in the sidebar stay, as the chat is beside them.
void _leavePagesAbove(BuildContext c) {
  bool page(Route<Object?> r) => r.settings is Page || r.isFirst;
  final NavigatorState root = Navigator.of(c, rootNavigator: true);
  final NavigatorState near = Navigator.of(c);
  final SelectedSidebarChat? sidebar = c
      .getInheritedWidgetOfExactType<SelectedSidebarChat>();
  if (near != root && sidebar == null) near.popUntil(page);
  root.popUntil(page);
}

String? _roomAt(String location) {
  final List<String> parts = Uri.parse(location).pathSegments;
  return parts.length == 2 && parts.first == "room" ? parts.last : null;
}
