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
void openChat(BuildContext c, Contact p, {String? room, bool replace = false}) {
  c.getInheritedWidgetOfExactType<SelectedSidebarChat>()?.onOpen?.call();
  final ProviderContainer scope = ProviderScope.containerOf(c, listen: false);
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
        c.hasPane ||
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
  if (c.hasPane) {
    if (showing == p.id) _leavePagesAbove(c);
    return;
  }
  unawaited(
    c.openPage<void>(
      Conversation(person: p, initialRoom: room),
      // Naming the chat it takes the place of makes that one leave as this
      // opens.
      screen: Screen("chat", {...screenIds(p), if (replace) ?showing}),
    ),
  );
}

/// Opens a thread (#236) over the chat with [p] it is in, at the message with
/// the event ID [at] when given. It stays on its own room, so it is opened
/// for only that one of the person's routes.
void openThread(BuildContext c, Contact p, ThreadRef thread, {String? at}) =>
    unawaited(
      c.openPage<void>(
        Conversation(
          person: p.copyWith(
            routes: [
              for (final r in p.routes)
                if (r.roomId == thread.room) r,
            ],
          ),
          initialRoom: thread.room,
          thread: thread,
          matches: [if (at != null) (thread.room, at)],
        ),
        screen: Screen("thread", {"${thread.room} ${thread.root}"}),
      ),
    );

/// Leaves the screens that were about [room], which this account has just
/// left, from [c], the details page of [p] it was left on. [p] is the
/// contact as it was before.
///
/// The page can be reached from more than the chat itself: the people of
/// another chat, or the directory beside one. So only what is about the room
/// closes:
///
/// - With other routes left, [p] still has a chat and a page. Both stay, and
///   a chat opened on [room] turns to one that is left.
/// - With none left, the page closes, and the chat too when it is the one
///   showing. Any other chat stays as it is.
void closeLeft(BuildContext c, Contact p, String room) {
  final ProviderContainer scope = ProviderScope.containerOf(c, listen: false);
  final GoRouter? router = GoRouter.maybeOf(c);
  final Selection? selected = scope.read(selectedChatProvider);
  final List<String> open = [
    if (router != null)
      for (final m in router.routerDelegate.currentConfiguration.matches)
        ?_roomAt(m.matchedLocation),
  ];
  final Endpoint? rest = p.routes.where((r) => r.roomId != room).firstOrNull;
  if (rest != null) {
    if (selected?.roomId == room) {
      scope.read(selectedChatProvider.notifier).open((
        personId: p.id,
        roomId: rest.roomId,
      ));
    }
    if (open.lastOrNull == room) {
      router!.go(Uri(pathSegments: ["", "room", rest.roomId]).toString());
    }
    return;
  }
  final Set<String> theirs = screenIds(p);
  final bool showing = router != null
      ? open.isNotEmpty && theirs.contains(open.last)
      : selected?.personId == p.id;
  final sidebar =
      c.getInheritedWidgetOfExactType<SelectedSidebarChat>() != null;
  if (selected?.personId == p.id) {
    scope.read(selectedChatProvider.notifier).open(null);
  }
  final NavigatorState near = Navigator.of(c);
  final NavigatorState root = Navigator.of(c, rootNavigator: true);
  if (!showing || (near != root && sidebar)) {
    // Another chat is behind this page, or the page is beside its chat.
    if (ModalRoute.of(c) case final page?) {
      page.isCurrent ? near.pop() : near.removeRoute(page);
    }
    if (!showing) return;
  }
  if (near != root && !sidebar) near.popUntil((r) => r.isFirst);
  if (router == null) {
    if (!c.hasPane) root.popUntil((r) => r.isFirst);
    return;
  }
  root.popUntil((r) => r.settings is Page || r.isFirst);
  // On a phone the chat may have been opened over another one, such as a
  // group whose member was tapped: that one is still there to go back to.
  open.length > 1 ? router.pop() : router.go("/");
}

/// Heard by the page of each chat and thread while it is there, for
/// [leavePagesAboveChats].
final class _Leaving extends ChangeNotifier {
  void leave() => notifyListeners();
}

final _leaving = _Leaving();

/// Closes what was opened on top of any chat, a thread or a contact's page,
/// before one is opened from outside: by a notification or a link. The router
/// only turns the chat's page to another room, with whatever is over it still
/// in front, where an answer would go to somebody else.
void leavePagesAboveChats() => _leaving.leave();

/// Has the chat or [thread] whose page [c] is follow [leavePagesAboveChats].
/// Returns what ends that.
VoidCallback followLeaving(BuildContext c, {required bool thread}) {
  void leave() {
    if (!c.mounted) return;
    if (!thread) return _leavePagesAbove(c);
    // Another chat was opened from this thread, and is what was left to.
    final ModalRoute<Object?>? page = ModalRoute.of(c);
    if (page != null && page.isActive) Navigator.of(c).removeRoute(page);
  }

  _leaving.addListener(leave);
  return () => _leaving.removeListener(leave);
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

/// The room of the chat in front in [router], null at the inbox.
String? roomInFront(GoRouter router) {
  final RouteMatchBase? top =
      router.routerDelegate.currentConfiguration.matches.lastOrNull;
  return top == null ? null : _roomAt(top.matchedLocation);
}

String? _roomAt(String location) {
  final List<String> parts = Uri.parse(location).pathSegments;
  return parts.length == 2 && parts.first == "room" ? parts.last : null;
}
