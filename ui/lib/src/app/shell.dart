import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, ObjectFlagProperty, StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../components/empty_state.dart";
import "../features/conversation/application/direct_share.dart";
import "../features/conversation/presentation/conversation_page.dart";
import "../features/conversation/presentation/incoming_share.dart";
import "../features/inbox/application/inbox_rows.dart";
import "../features/inbox/presentation/inbox_page.dart";
import "../features/openbubbles/application/alert_people.dart";
import "../features/openbubbles/application/alerts.dart";
import "../features/openbubbles/application/network.dart"
    show localIMessageProvider;
import "../features/people/application/address_book.dart";
import "../features/people/application/people.dart";
import "../features/people/domain/app_profile.dart";
import "../features/push/application/push.dart";
import "../features/session/application/account.dart";
import "../features/session/data/live_session.dart";
import "../features/session/domain/session.dart";
import "../features/settings/application/control.dart";
import "../shared/debug.dart";
import "pane_switch.dart";
import "theme.dart";

/// Exposes which contact is open in the detail pane so the sidebar or the
/// rail can keep its active row highlighted across both GoRouter and
/// in-memory selection updates.
class SelectedSidebarChat extends InheritedWidget {
  const new({
    required this.personId,
    required super.child,
    this.onOpen,
    super.key,
  });

  final String? personId;

  /// Called as a chat is opened from here.
  final VoidCallback? onOpen;

  static ({String? personId})? maybeOf(BuildContext context) {
    final SelectedSidebarChat? found = context
        .dependOnInheritedWidgetOfExactType<SelectedSidebarChat>();
    return found == null ? null : (personId: found.personId);
  }

  @override
  bool updateShouldNotify(SelectedSidebarChat oldWidget) =>
      personId != oldWidget.personId;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("personId", personId))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onOpen", onOpen));
  }
}

/// The sidebar's pages, tab and scroll, and its width, and the rail that
/// stands for it in a narrower window. Each address with a chat in it is a
/// page with a [Shell] of its own, so they pass one sidebar between them.
class _Sidebar {
  final nav = GlobalKey<NavigatorState>();
  final width = ValueNotifier<double>(384);
  final GlobalKey rail = GlobalKey();
  final panel = ValueNotifier<RailPanel?>(null);
  final panelPages = GlobalKey<NavigatorState>();

  /// What is beside them, so that one chat also crosses to the next, or to
  /// none, when that is another page.
  final GlobalKey pane = GlobalKey();
}

/// Each session's sidebar.
final _sidebars = Expando<_Sidebar>();

/// How wide the strip along the sidebar's edge is that drags to resize it.
const _handle = 6.0;

/// Desktop and web layout D (locked 12-02 20:40): a tonal sidebar, square and
/// flush to the window edges, holding the phone inbox; the conversation flat
/// on the window background. The sidebar starts at 384 dp and drags between
/// 320 and 560 dp.
///
/// A computer's window under [wide] has the [InboxRail] in its place.
class Shell extends HookConsumerWidget {
  const new({this.room, super.key});
  final String? room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    // The alerts hook listens to Control itself and diffs what it needs.
    // Selecting the instance keeps the shell from rebuilding the whole
    // window on every unrelated preference write.
    useIMessageAlerts(
      ref.watch(controlProvider(session).select((c) => c)),
      local: ref.watch(localIMessageProvider),
    );
    _useIMessagePeople(ref, session);
    final _Sidebar sidebar = _sidebars[session] ??= _Sidebar();
    final double width = useValueListenable(sidebar.width);
    // Only the shell in front holds the sidebar; the ones under it keep its
    // place.
    final GoRouter? router = GoRouter.maybeOf(context);
    useListenable(router?.routerDelegate);
    final bool front = router == null || _front(router) == room;
    useIncomingShares(context, active: front);
    useEffect(() {
      if (!front || !pushSupported || session is! LiveSession) return null;
      final ProviderSubscription<IList<ShareChat>?> subscription = ref
          .listenManual(directShareProvider(session), (before, chats) {
            if (chats != null && chats != before) {
              unawaited(
                publishShareChats(chats).catchError((Object _) {
                  trace("Android share suggestions unavailable");
                }),
              );
            }
          }, fireImmediately: true);
      return subscription.close;
    }, [front, session]);
    final bool expanded = context.hasPane;
    final bool rail = context.hasRail;
    // A panel left open does not come back when the window narrows again.
    useEffect(() {
      if (rail) return null;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => sidebar.panel.value = null,
      );
      return null;
    }, [rail, sidebar]);
    final ModalRoute<Object?>? self = ModalRoute.of(context);
    // Widening the window folds pages the phone UI pushed above the shell back
    // into it: the open chat is already the selection, so it shows in the pane.
    useEffect(() {
      if (expanded && GoRouter.maybeOf(context) == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            Navigator.of(context).popUntil((r) => r == self || r.isFirst);
          }
        });
      }
      return null;
    }, [expanded, self]);
    final ThemeData base = Theme.of(context);
    final Color tonal = base.colorScheme.surfaceContainerLow;
    final Selection? selected = room == null
        ? ref.watch(selectedChatProvider)
        : null;
    // The selection names a person, and a room of theirs. An invite is
    // nobody until it is accepted (#242); then its room may turn out to be
    // a saved person's, under their id. The room is still the one that was
    // opened, so the pane follows it to whoever holds it now.
    final Contact? person = ref.watch(
      contactsProvider(session).select((people) {
        final IList<Contact>? list = people.value;
        if (list == null) return null;
        Contact? holding(String? id) => id == null
            ? null
            : list
                  .where((p) => p.routes.any((r) => r.roomId == id))
                  .firstOrNull;
        return room != null
            ? holding(room)
            : list.where((p) => p.id == selected?.personId).firstOrNull ??
                  holding(selected?.roomId);
      }),
    );
    // Then the selection says who it is, for everything else that reads it.
    final ({String personId, String? roomId})? moved =
        selected != null && person != null && person.id != selected.personId
        ? (personId: person.id, roomId: selected.roomId)
        : null;
    useEffect(() {
      if (moved == null) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && ref.read(selectedChatProvider) == selected) {
          ref.read(selectedChatProvider.notifier).open(moved);
        }
      });
      return null;
    }, [moved, selected]);
    final Conversation? chat = person == null
        ? null
        : Conversation(
            // The sender is part of a conversation, not its identity. A
            // route change should preserve the scroll anchor and selection.
            key: ValueKey((session, person.id)),
            person: person,
            initialRoom: room ?? selected?.roomId,
          );
    final ValueNotifier<bool> sidebarCanPop = useState(false);
    final ValueNotifier<bool> chatCanPop = useState(false);
    final String? chatId = person?.id;
    final GlobalKey<NavigatorState> chatNav = useMemoized(
      () => GlobalKey<NavigatorState>(debugLabel: chatId),
      [chatId],
    );
    useEffect(() {
      chatCanPop.value = false;
      return null;
      // ignore_keys: chatId, front
    }, [chatId, front]);
    useEffect(() {
      if (rail || !front) sidebarCanPop.value = false;
      return null;
    }, [rail, front]);
    if (!expanded) {
      return room != null && chat != null ? chat : const Inbox();
    }
    // The inbox and the open chat show the same person's avatar side by side
    // in one page, and a page may hold only one hero per tag.
    return HeroMode(
      enabled: false,
      child: PopScope<void>(
        canPop: !chatCanPop.value && !sidebarCanPop.value,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          if (chatCanPop.value) {
            chatNav.currentState?.maybePop();
          } else if (sidebarCanPop.value) {
            sidebar.nav.currentState?.maybePop();
          }
        },
        child: Scaffold(
          // The pages in it make room for the keyboard themselves: the chat has
          // to know how far it reaches.
          resizeToAvoidBottomInset: false,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: rail ? railWidth : width + _handle,
                    child: rail
                        ? null
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              if (front)
                                Theme(
                                  data: base.copyWith(
                                    scaffoldBackgroundColor: tonal,
                                    appBarTheme: base.appBarTheme.copyWith(
                                      backgroundColor: tonal,
                                    ),
                                    // Clear of the handle over the sidebar's edge.
                                    scrollbarTheme: base.scrollbarTheme
                                        .copyWith(crossAxisMargin: _handle + 2),
                                  ),
                                  child: ColoredBox(
                                    color: tonal,
                                    child: SelectedSidebarChat(
                                      personId: person?.id,
                                      child:
                                          NotificationListener<
                                            NavigationNotification
                                          >(
                                            onNotification: (n) {
                                              if (n.canHandlePop !=
                                                  sidebarCanPop.value) {
                                                sidebarCanPop.value =
                                                    n.canHandlePop;
                                              }
                                              return false;
                                            },
                                            child: Navigator(
                                              key: sidebar.nav,
                                              onGenerateRoute: (_) =>
                                                  MaterialPageRoute<void>(
                                                    builder: (_) =>
                                                        const Inbox(),
                                                  ),
                                            ),
                                          ),
                                    ),
                                  ),
                                ),
                              PositionedDirectional(
                                end: 0,
                                top: 0,
                                bottom: 0,
                                width: _handle,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.resizeColumn,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.translucent,
                                    onHorizontalDragUpdate: (d) =>
                                        sidebar.width.value =
                                            (sidebar.width.value + d.delta.dx)
                                                .clamp(320, 560)
                                                .toDouble(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  Expanded(
                    // The same chat as the window crosses [wide].
                    key: const ValueKey("chat pane"),
                    child: !front
                        ? const SizedBox.shrink()
                        : PaneSwitch(
                            key: sidebar.pane,
                            child: chat == null
                                ? const EmptyState(
                                    key: ValueKey("no chat"),
                                    Symbols.forum_rounded,
                                    "No chat open",
                                    "Pick a chat on the left, or start one with +.",
                                  )
                                // A route's modal barrier hides everything painted
                                // before it from screen readers, up to the nearest
                                // semantics boundary. This one keeps the inbox
                                // readable beside the chat.
                                : Semantics(
                                    key: chat.key,
                                    container: true,
                                    child:
                                        NotificationListener<
                                          NavigationNotification
                                        >(
                                          onNotification: (n) {
                                            if (n.canHandlePop !=
                                                chatCanPop.value) {
                                              chatCanPop.value = n.canHandlePop;
                                            }
                                            return false;
                                          },
                                          child: Navigator(
                                            key: chatNav,
                                            // A declarative page updates the sender even
                                            // when the same person's wide detail pane
                                            // remains mounted.
                                            pages: [
                                              MaterialPage<void>(child: chat),
                                            ],
                                            onDidRemovePage: (_) {},
                                          ),
                                        ),
                                  ),
                          ),
                  ),
                ],
              ),
              if (rail && front)
                SelectedSidebarChat(
                  personId: person?.id,
                  onOpen: () => sidebar.panel.value = null,
                  child: InboxRail(
                    key: sidebar.rail,
                    panel: sidebar.panel,
                    pages: sidebar.panelPages,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("room", room));
  }
}

/// Keeps the names and pictures on iMessage notifications the contacts' own.
void _useIMessagePeople(WidgetRef ref, LoomSession session) {
  final bool local = ref.watch(localIMessageProvider);
  useEffect(() {
    if (!pushSupported || !local || session is! LiveSession) return null;
    Profiles? next;
    var busy = false;
    var closed = false;
    Future<void> send() async {
      if (busy) return;
      busy = true;
      while (next != null && !closed) {
        final Profiles profiles = next!;
        next = null;
        try {
          final List<AlertPerson> people = await alertPeople(
            profiles,
            (handle, profile) => contactFace(
              session,
              profile,
              id: handle,
              photoField: (field) => closed
                  ? null
                  : ref.read(addressBookProvider(session)).photoField(field),
            ),
          );
          // Newer names are already waiting, or the account is gone.
          if (next == null && !closed) await sendIMessagePeople(people);
        } on Object {
          trace("iMessage contacts unavailable");
        }
      }
      busy = false;
    }

    final ProviderSubscription<Profiles> names = ref.listenManual(
      profilesProvider(session),
      (_, profiles) {
        // Until the address book has loaded there is no one to send, and the
        // last list still holds.
        if (profiles.byUser.isEmpty) return;
        next = profiles;
        unawaited(send());
      },
      fireImmediately: true,
    );
    return () {
      closed = true;
      names.close();
    };
  }, [ref, session, local]);
}

/// The room of the last page in [router] that is a [Shell], null for the one
/// without a room.
String? _front(GoRouter router) {
  for (final RouteMatchBase match
      in router.routerDelegate.currentConfiguration.matches.reversed) {
    switch (Uri.parse(match.matchedLocation).pathSegments) {
      case []:
        return null;
      case ["room", final String room]:
        return room;
    }
  }
  return null;
}

/// Esc goes back one step, where nothing closer to the focus took it: out of
/// a page, a search or a selection. Beside the chat it never closes the chat
/// itself, only what is open over it or in the sidebar.
KeyEventResult escapeBack(
  KeyEvent key,
  NavigatorState? root,
  LoomSession? session,
) {
  if (key is! KeyDownEvent ||
      key.logicalKey != LogicalKeyboardKey.escape ||
      root == null) {
    return KeyEventResult.ignored;
  }
  final BuildContext? focus = primaryFocus?.context;
  // An input method's own Esc drops the word it is composing.
  if (focus
          ?.findAncestorStateOfType<EditableTextState>()
          ?.textEditingValue
          .isComposingRangeValid ??
      false) {
    return KeyEventResult.ignored;
  }
  final NavigatorState near =
      (focus == null ? null : Navigator.maybeOf(focus)) ?? root;
  final _Sidebar? sidebar = session == null ? null : _sidebars[session];
  // The sidebar, or the rail in its place.
  final BuildContext? side =
      sidebar?.nav.currentContext ?? sidebar?.rail.currentContext;
  final bool beside = side != null && (ModalRoute.of(side)?.isCurrent ?? false);
  final bool panel = beside && sidebar!.panel.value != null;
  for (final NavigatorState nav in {
    if (panel)
      ?sidebar.panelPages.currentState
    else ...[
      if (!beside || near != root) near,
      if (beside) ?sidebar!.nav.currentState else root,
    ],
  }) {
    late Route<Object?> top;
    nav.popUntil((route) {
      top = route;
      return true;
    });
    // Menus and dialogs close on their own Esc, or refuse to.
    if (top is PopupRoute) return KeyEventResult.ignored;
    if (top.popDisposition == RoutePopDisposition.bubble) continue;
    nav.maybePop();
    return KeyEventResult.handled;
  }
  if (panel) {
    sidebar.panel.value = null;
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}
