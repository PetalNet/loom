import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/gestures.dart"
    show PointerDeviceKind, kSecondaryMouseButton;
import "package:flutter/services.dart" show LogicalKeyboardKey;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_ui.dart";
import "package:loom_ui_shell/src/features/media/presentation/shared_media.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/people/presentation/call_menu.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_backdrop.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_edit_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_link_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_media_viewer.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/people/presentation/start_chat_card.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

// Minimal valid 1x1 PNG for banner & avatar persistence tests.
final Uint8List _tinyPng = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=",
);

RoomSummary _room(
  String id,
  String name, {
  String network = "imessage",
  List<String> handles = const [],
  bool isDirect = true,
  bool isChannel = false,
  List<Typer> faces = const [],
  int? lastTs,
  String? lastMessage,
  String? avatar,
}) => RoomSummary(
  faces: faces,
  avatar: avatar,
  reactions: true,
  id: id,
  name: name,
  unread: BigInt.zero,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: network,
  dmIdentifiers: handles,
  isDirect: isDirect,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: isChannel,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
  lastTs: lastTs == null ? null : BigInt.from(lastTs),
  lastMessage: lastMessage,
);

class _FixtureSession extends MockLoom {
  new(this._rooms);
  final List<RoomSummary> _rooms;

  @override
  String? get addressBook => null;

  @override
  Stream<List<RoomSummary>> rooms() => Stream.value(_rooms);

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => _tinyPng;
}

class _GroupOfTwo extends _FixtureSession {
  new(super._rooms);

  @override
  Future<List<Typer>> mentionCandidates({required String roomId}) async => [
    const Typer(userId: "@ann:example.org", name: "Ann"),
  ];
}

/// Has its photos at the contact page's size; any other never comes.
class _PhotoAt86 extends _FixtureSession {
  new(super._rooms);
  final sides = <int>[];

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) {
    sides.add(width ?? 0);
    return width == 86 * 3
        ? Future.syncValue(_tinyPng)
        : Completer<List<int>>().future;
  }
}

/// Offers [target] to everyone.
class _Offering extends NetworkRegistry {
  new(super.registered, this.target);
  final NewChatTarget target;

  @override
  Iterable<NewChatTarget> destinations(List<String> handles) => [target];
}

void main() {
  test(
    "banner and avatar overrides round-trip through ContactStore merge",
    () async {
      final session = MockLoom();
      final a = AddressBook(session, null, noLinks);
      final b = AddressBook(session, null, noLinks);
      addTearDown(a.dispose);
      addTearDown(b.dispose);

      await a.setBanner("c1", _tinyPng);
      await a.setAvatarBytes("c1", _tinyPng);
      check(a.banner("c1")).isNotNull();
      check(a.photo("c1")).isNotNull();
      check(a.hasAvatarOverride("c1")).isTrue();

      b.store.merge(a.store.encode());
      check(b.banner("c1")).isNotNull();
      check(b.photo("c1")).isNotNull();

      await a.setAvatarSource("c1", "mxc://example.org/avatar");
      check(a.customAvatar("c1")).isNull();
      check(a.avatarSource("c1")).equals("mxc://example.org/avatar");

      await a.resetAvatar("c1");
      await a.setBanner("c1", null);
      check(a.hasAvatarOverride("c1")).isFalse();
      check(a.banner("c1")).isNull();
    },
  );

  group("a contact with two networks on one number", () {
    /// Maya's page, opened from a button.
    Future<void> open(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(420, 860));
      addTearDown(() => t.binding.setSurfaceSize(null));

      final int now = clock.now().millisecondsSinceEpoch;
      final session = _FixtureSession([
        _room(
          "!imsg",
          "Maya Linden",
          handles: const ["tel:+15552348910"],
          lastTs: now - 3600 * 1000,
          lastMessage: "See you soon",
        ),
        _room(
          "!gmsg",
          "Maya Linden",
          network: "gmessages",
          handles: const ["tel:+15552348910"],
          lastTs: now - 7200 * 1000,
          lastMessage: "On my way",
        ),
        _room(
          "!group",
          "Weekend Plans",
          network: "whatsapp",
          isDirect: false,
          faces: const [
            Typer(userId: "@maya:example.org", name: "Maya Linden"),
            Typer(userId: "@alex:example.org", name: "Alex"),
          ],
        ),
        // A Matrix space's room is still a group of people (#42); a server's
        // channel is not.
        for (final (id, name, network) in [
          ("!beds", "Raised Beds", "matrix"),
          ("!lounge", "Server Lounge", "discordgo"),
        ])
          _room(
            id,
            name,
            network: network,
            isDirect: false,
            isChannel: true,
            faces: const [
              Typer(userId: "@maya:example.org", name: "Maya Linden"),
              Typer(userId: "@alex:example.org", name: "Alex"),
            ],
          ),
      ]);

      late AddressBook book;
      late Contact maya;
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                book = ref.watch(addressBookProvider(session));
                final Contact? card = book.cards
                    .where((c) => c.name == "Maya Linden")
                    .firstOrNull;
                if (card == null) return const SizedBox.shrink();
                maya = card;
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => openContactProfile(context, maya),
                      child: const Text("Open profile"),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      // These routes were explicitly combined across services.
      book
        ..join(book.sources["!imsg"]!, book.sources["!gmsg"]!)
        ..update(book.rooms);
      await t.pumpAndSettle();
      await t.tap(find.text("Open profile"));
      await t.pumpAndSettle();
    }

    testWidgets("is one number with both networks under it", (t) async {
      await open(t);
      // Hero & Action dock. Chat is the dock button only; the settings tile
      // of the same name is gone (#406).
      check(find.text("Maya Linden")).findsOne();
      check(find.text("Call")).findsOne();
      check(find.text("Chat")).findsOne();
      check(find.text("Networks")).findsOne();

      // Phone number is deduplicated once with both network chips underneath.
      check(find.text("+15552348910")).findsOne();
      check(find.text("iMessage")).findsOne();
      check(find.text("Google Messages")).findsOne();
    });

    testWidgets("copies the number in place, with no snackbar", (t) async {
      await open(t);
      // Tapping handle copies inline with "Copied" subtitle (no snackbar).
      await t.tap(find.text("+15552348910"));
      await t.pump();
      check(find.text("Copied")).findsOne();
      check(find.byType(SnackBar)).findsNothing();
    });

    testWidgets("lists the groups in common, and no media card without media", (
      t,
    ) async {
      await open(t);
      // Real group in common is shown.
      check(find.text("Groups in common")).findsOne();
      check(find.text("Weekend Plans")).findsOne();
      check(find.text("Raised Beds")).findsOne();
      check(find.text("Server Lounge")).findsNothing();

      // No shared media, so no media card.
      check(find.text("Media")).findsNothing();
      check(find.text("No media yet")).findsNothing();
    });

    testWidgets(
      "opens Chat settings from the gear beside the menu, and nowhere else",
      (t) async {
        await open(t);
        // #406: Chat settings is a gear in the top bar, level with Back and
        // the menu, and it is the page's only way in: the tile is gone.
        check(find.text("Alerts & mute")).findsNothing();
        final Finder gear = find.byTooltip("Chat settings");
        check(gear).findsOne();
        check(t.getCenter(gear).dy)
            .equals(t.getCenter(find.byTooltip("Back")).dy);
        check(t.getCenter(gear).dy)
            .equals(t.getCenter(find.byTooltip("More options")).dy);
        check(t.getCenter(gear).dx)
            .isLessThan(t.getCenter(find.byTooltip("More options")).dx);
        await t.tap(gear);
        await t.pumpAndSettle();
        check(find.byType(RouteSettingsPage)).findsOne();
        // Ghost Mode has one control for a contact, and it is not in here.
        check(find.textContaining("Ghost Mode for")).findsNothing();
        await t.pageBack();
        await t.pumpAndSettle();
      },
    );

    testWidgets("turns Ghost Mode on in its tile, with no snackbar", (t) async {
      await open(t);
      // Ghost bento tile toggles in-place with zero snackbar.
      check(find.text("Ghost")).findsOne();
      check(find.text("Off")).findsOne();
      await t.tap(find.text("Ghost"));
      await t.pumpAndSettle();
      check(find.text("On")).findsOne();
      check(find.byType(SnackBar)).findsNothing();
    });

    testWidgets(
      "opens Ghost Mode's timers on a right click, not a held mouse",
      (t) async {
        await open(t);
        // A mouse right-clicks for Ghost Mode's timers; holding does nothing.
        final TestGesture hold = await t.startGesture(
          t.getCenter(find.text("Ghost")),
          kind: PointerDeviceKind.mouse,
        );
        await t.pump(const Duration(seconds: 1));
        check(find.byType(ChoiceChip)).findsNothing();
        await hold.cancel();
        await hold.removePointer();
        await t.pumpAndSettle();
        await t.tap(
          find.text("Ghost"),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await t.pumpAndSettle();
        check(find.byType(ChoiceChip)).findsAtLeast(1);
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();
      },
    );

    testWidgets("has a network's own menu on a right click", (t) async {
      await open(t);
      // A right-click on a network chip opens a plain context menu.
      await t.tap(
        find.text("Google Messages"),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await t.pumpAndSettle();
      final Finder item = find.widgetWithText(
        MenuItemButton,
        "Open Google Messages",
      );
      check(item).findsOne();
      check(find.widgetWithText(MenuItemButton, "Unlink Google Messages"))
          .findsOne();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      check(item).findsNothing();
    });

    testWidgets("unlinks a network only after a yes", (t) async {
      await open(t);
      // Long-pressing a network chip opens anchored menu -> Unlink confirmation.
      await t.longPress(find.text("Google Messages"));
      await t.pumpAndSettle();
      check(find.text("Unlink Google Messages")).findsOne();
      await t.tap(find.text("Unlink Google Messages"));
      await t.pumpAndSettle();
      check(find.text("Unlink Google Messages?")).findsOne();
      check(find.textContaining("No messages are deleted.")).findsOne();
      // No leaves the channel where it is.
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      check(find.text("Google Messages")).findsOne();
      await t.longPress(find.text("Google Messages"));
      await t.pumpAndSettle();
      await t.tap(find.text("Unlink Google Messages"));
      await t.pumpAndSettle();
      await t.tap(find.text("Unlink"));
      await t.pumpAndSettle();
      check(find.text("Google Messages")).findsNothing();
      check(find.text("iMessage")).findsOne();
    });
  });

  // #405: the choices sit under the picture, a swipe moves between them,
  // and each one is saved as it is landed on.
  testWidgets("swiping the photo viewer picks a photo and saves it live", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final session = _FixtureSession([
      _room(
        "!imsg",
        "Maya Linden",
        handles: const ["tel:+15552348910"],
        avatar: "first",
      ),
      _room(
        "!gmsg",
        "Maya Linden",
        network: "gmessages",
        handles: const ["tel:+15552348910"],
        avatar: "second",
      ),
    ]);

    late AddressBook book;
    late String id;
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              book = ref.watch(addressBookProvider(session));
              final Contact? card = book.cards
                  .where((c) => c.name == "Maya Linden")
                  .firstOrNull;
              if (card == null) return const SizedBox.shrink();
              id = book.store.root(card.id);
              return ContactMediaViewer.avatar(contact: card);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    // These routes were explicitly combined across services.
    book
      ..join(book.sources["!imsg"]!, book.sources["!gmsg"]!)
      ..update(book.rooms);
    await t.pumpAndSettle();
    final Finder pager = find.byKey(ContactMediaViewer.pagerKey);
    check(t.getCenter(pager).dx).equals(210);
    check(find.text("Edit photo")).findsNothing();
    check(find.text("Done")).findsNothing();
    check(find.byTooltip("Close")).findsOne();
    // Both accounts' photos are offered under the picture, the one in use
    // named beneath it.
    check(find.text("iMessage")).findsExactly(2);
    check(find.text("Google Messages")).findsOne();
    check(book.hasAvatarOverride(id)).isFalse();

    await t.drag(pager, const Offset(-300, 0));
    await t.pumpAndSettle();
    check(book.avatarSource(id)).equals("second");
    check(find.text("Google Messages")).findsExactly(2);

    // Back on the photo used by default: nothing is pinned.
    await t.drag(pager, const Offset(300, 0));
    await t.pumpAndSettle();
    check(book.hasAvatarOverride(id)).isFalse();

    // Tapping a choice goes to it as well.
    await t.tap(find.text("Google Messages"));
    await t.pumpAndSettle();
    check(book.avatarSource(id)).equals("second");
  });

  test("picking another photo sets an upload aside; only removing deletes "
      "it", () async {
    final session = MockLoom();
    final a = AddressBook(session, null, noLinks);
    final b = AddressBook(session, null, noLinks);
    addTearDown(a.dispose);
    addTearDown(b.dispose);

    await a.setAvatarBytes("c1", _tinyPng);
    await a.setAvatarSource("c1", "mxc://example.org/avatar");
    check(a.customAvatar("c1")).isNull();
    check(a.photo("c1")).isNull();
    check(a.uploadedAvatar("c1")).isNotNull().deepEquals(_tinyPng);
    b.store.merge(a.store.encode());
    check(b.uploadedAvatar("c1")).isNotNull();
    check(b.avatarSource("c1")).equals("mxc://example.org/avatar");

    await a.resetAvatar("c1");
    check(a.hasAvatarOverride("c1")).isFalse();
    check(a.uploadedAvatar("c1")).isNotNull();

    // Back in use, it is stored once.
    await a.setAvatarBytes("c1", a.uploadedAvatar("c1")!);
    check(a.customAvatar("c1")).isNotNull();
    check(a.store.get("avatarKept/c1")).isNull();

    await a.resetAvatar("c1");
    await a.removeAvatarUpload("c1");
    check(a.uploadedAvatar("c1")).isNull();
    check(a.hasAvatarOverride("c1")).isFalse();
  });

  // Swiping saves as it goes, so looking at another photo must not delete
  // the uploaded one from storage.
  testWidgets("swiping away from an uploaded photo keeps it as a choice", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final session = _FixtureSession([
      _room(
        "!imsg",
        "Maya Linden",
        handles: const ["tel:+15552348910"],
        avatar: "first",
      ),
    ]);

    late AddressBook book;
    late String id;
    Widget app({required bool open}) => ProviderScope(
      overrides: [...previewOverrides(session)],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) {
            book = ref.watch(addressBookProvider(session));
            final Contact? card = book.cards
                .where((c) => c.name == "Maya Linden")
                .firstOrNull;
            if (card == null || !open) return const SizedBox.shrink();
            id = book.store.root(card.id);
            return ContactMediaViewer.avatar(contact: card);
          },
        ),
      ),
    );
    await t.pumpWidget(app(open: true));
    await t.pumpAndSettle();
    await t.runAsync(() => book.setAvatarBytes(id, _tinyPng));

    // Opened on the upload, which is the photo in use.
    await t.pumpWidget(app(open: false));
    await t.pumpWidget(app(open: true));
    await t.pumpAndSettle();
    check(find.text("Custom photo")).findsExactly(2);
    check(find.text("Remove custom photo")).findsOne();

    await t.drag(
      find.byKey(ContactMediaViewer.pagerKey),
      const Offset(-300, 0),
    );
    await t.pumpAndSettle();
    check(book.customAvatar(id)).isNull();
    check(book.hasAvatarOverride(id)).isFalse();
    check(book.uploadedAvatar(id)).isNotNull();

    // Closed and opened again: it opens on the account photo now in use,
    // and the upload is still there to go back to.
    await t.pumpWidget(app(open: false));
    await t.pumpWidget(app(open: true));
    await t.pumpAndSettle();
    check(find.text("iMessage")).findsExactly(2);
    check(find.text("Custom photo")).findsOne();
    await t.tap(find.text("Custom photo"));
    await t.pumpAndSettle();
    check(book.customAvatar(id)).isNotNull();

    // Removing it is the one thing that deletes it.
    await t.ensureVisible(find.text("Remove custom photo"));
    await t.tap(find.text("Remove custom photo"));
    await t.pumpAndSettle();
    check(book.uploadedAvatar(id)).isNull();
    check(find.text("Custom photo")).findsNothing();
  });

  group("a contact with another chat to link", () {
    /// Maya's page, opened from a button.
    Future<void> open(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(420, 860));
      addTearDown(() => t.binding.setSurfaceSize(null));

      final session = _FixtureSession([
        _room("!imsg", "Maya Linden", handles: const ["tel:+15552348910"]),
        _room(
          "!ig",
          "Maya H",
          network: "instagram",
          handles: const ["@maya"],
          lastMessage: "Check out this photo",
        ),
      ]);

      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final AddressBook book = ref.watch(
                  addressBookProvider(session),
                );
                final Contact? maya = book.cards
                    .where((c) => c.name == "Maya Linden")
                    .firstOrNull;
                if (maya == null) return const SizedBox.shrink();
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => openContactProfile(context, maya),
                      child: const Text("Open profile"),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("Open profile"));
      await t.pumpAndSettle();
    }

    testWidgets("shows the picture full screen, with its choices under it", (
      t,
    ) async {
      await open(t);
      // Tap Avatar -> fullscreen viewer with the choices already under the
      // picture: no Edit photo step, nothing to confirm, one X to close.
      await t.tap(find.byType(Avatar).first);
      await t.pumpAndSettle();
      check(find.byType(ContactMediaViewer)).findsOne();
      check(find.text("Edit photo")).findsNothing();
      check(find.text("Choose from library")).findsOne();
      check(find.text("Done")).findsNothing();
      check(find.text("Cancel")).findsNothing();
      // The picture sits on the screen's centre line.
      check(
        t
            .getCenter(
              find.descendant(
                of: find.byKey(ContactMediaViewer.pagerKey),
                matching: find.byType(Avatar),
              ),
            )
            .dx,
      ).equals(210);
      // It is only the picture, with no network's mark on it.
      check(
        find.descendant(
          of: find.byKey(ContactMediaViewer.pagerKey),
          matching: find.byType(Mark),
        ),
      ).findsNothing();
      await t.tap(find.byTooltip("Close"));
      await t.pumpAndSettle();
    });

    testWidgets("adds an email from Edit details in the menu", (t) async {
      await open(t);
      // Top-right ⋮ menu -> Edit details -> Apple-calm full-page editor.
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      check(find.text("Edit details")).findsOne();
      check(find.text("Add banner")).findsOne();
      check(find.text("Manage networks")).findsOne();
      check(find.text("Share contact")).findsOne();
      await t.tap(find.text("Edit details"));
      await t.pumpAndSettle();
      check(find.byType(ContactEditPage)).findsOne();
      check(find.text("Cancel")).findsOne();
      check(find.text("Done")).findsOne();
      check(find.text("mobile")).findsOne();
      await t.tap(find.text("mobile"));
      await t.pump();
      check(find.text("home")).findsOne();
      await t.tap(find.text("add email"));
      await t.pump();
      await t.enterText(
        find.widgetWithText(TextField, "Email address"),
        "maya@example.com",
      );
      await t.tap(find.text("Done"));
      await t.pumpAndSettle();
      check(find.text("maya@example.com")).findsOne();
    });

    testWidgets("links the suggested chat from Link", (t) async {
      await open(t);
      // + Link opens full-screen Networks / Linking page with Suggested + floating dock.
      await t.tap(find.text("Link"));
      await t.pumpAndSettle();
      check(find.byType(ContactLinkPage)).findsOne();
      check(find.text("Networks for Maya Linden")).findsOne();
      check(find.textContaining("Channels for")).findsNothing();
      check(find.text("Linked")).findsOne();
      check(find.text("Suggested")).findsOne();
      await t.tap(find.text("Maya H"));
      await t.pumpAndSettle();
      check(find.text("Link (1)")).findsOne();
      await t.tap(find.text("Link (1)"));
      await t.pumpAndSettle();
      check(find.text("@maya")).findsOne();
      check(find.text("Instagram")).findsAtLeast(1);
    });
  });

  /// Opens a page from inside the app's own scope.
  Future<void> show(
    WidgetTester t,
    MockLoom session,
    String name,
    void Function(BuildContext context, Contact card) open,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final Contact? card = ref
                  .watch(addressBookProvider(session))
                  .cards
                  .where((c) => c.name == name)
                  .firstOrNull;
              return TextButton(
                onPressed: card == null ? null : () => open(context, card),
                child: const Text("Open"),
              );
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
  }

  // #118: the edit page asks for the same photo a little larger. It showed
  // the letter until that came, with the photo just seen still in hand.
  testWidgets("the edit page opens on the photo the contact page shows", (
    t,
  ) async {
    final session = _PhotoAt86([_room("!one", "Suri Vale", avatar: "face")]);
    await show(
      t,
      session,
      "Suri Vale",
      (context, card) => unawaited(openContactProfile(context, card)),
    );
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("More options"));
    await t.pumpAndSettle();
    await t.tap(find.text("Edit details"));
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (find.byType(ContactEditPage).evaluate().isNotEmpty) break;
    }
    // The page's very first frame.
    final Finder photo = find.descendant(
      of: find.byType(ContactEditPage),
      matching: find.byType(Avatar),
    );
    check(find.descendant(of: photo, matching: find.text("SV"))).findsNothing();
    check(
      t
          .widgetList<RawImage>(
            find.descendant(of: photo, matching: find.byType(RawImage)),
          )
          .where((image) => image.image != null),
    ).isNotEmpty();
    await t.pumpAndSettle();
    // Each page's own size, and no smaller one for the wait.
    check(session.sides).deepEquals([86 * 3, 94 * 3]);
  });

  testWidgets("a group's people include you", (t) async {
    final session = _GroupOfTwo([
      _room("!group", "Trip planning", isDirect: false),
    ]);
    await show(
      t,
      session,
      "Trip planning",
      (context, card) => unawaited(openContactProfile(context, card)),
    );
    check(find.textContaining("2 people")).findsOne();
    check(find.textContaining("1 people")).findsNothing();
  });

  testWidgets("a new chat whose room never shows up is let go", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = _FixtureSession([
      _room(
        "!sig",
        "Maya Linden",
        network: "signal",
        handles: ["+15552348910"],
      ),
    ]);
    var released = 0;
    final NewChatTarget target = (
      service: Network.imessage,
      sender: "+15552340000",
      recipient: "+15552348910",
      begin: () async => "!never",
      release: () => released++,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          networkRegistryProvider(session).overrideWith(
            (ref) => _Offering([
              MatrixAdapter(session, ref.read(controlProvider(session))),
            ], target),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final Contact? maya = ref
                  .watch(addressBookProvider(session))
                  .cards
                  .where((c) => c.name == "Maya Linden")
                  .firstOrNull;
              return TextButton(
                onPressed: maya == null
                    ? null
                    : () => openContactProfile(context, maya),
                child: const Text("Open profile"),
              );
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Open profile"));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(StartChatCard),
        matching: find.text("iMessage"),
      ),
    );
    // The room list has a while to name the room.
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    check(released).equals(0);
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    check(released).equals(1);
    check(find.byType(Conversation)).findsNothing();
  });

  testWidgets("a namesake is suggested in any script", (t) async {
    final session = _FixtureSession([
      _room("!one", "Иван Петров", handles: const ["tel:+15552348910"]),
      _room("!two", "Иван П", network: "instagram", handles: const ["@ivan"]),
      _room("!three", "Анна Котова", network: "discord"),
    ]);
    await show(
      t,
      session,
      "Иван Петров",
      (context, card) => Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => ContactLinkPage(contact: card)),
      ),
    );
    final double suggested = t.getTopLeft(find.text("Suggested")).dy;
    final double others = t.getTopLeft(find.text("From chats")).dy;
    final double namesake = t.getTopLeft(find.text("Иван П")).dy;
    check(namesake > suggested && namesake < others).isTrue();
    check(t.getTopLeft(find.text("Анна Котова")).dy).isGreaterThan(others);
  });

  testWidgets(
    "Combine with in the chat menu opens the linking page, phone contacts included",
    (t) async {
      await t.binding.setSurfaceSize(const Size(420, 860));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final session = _FixtureSession([
        _room("!imsg", "Maya Linden", handles: const ["tel:+15552348910"]),
        _room("!ig", "Sam Ortiz", network: "instagram", lastMessage: "hey"),
        _room("!group", "Trip planning", isDirect: false),
      ]);
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );
      await t.pumpWidget(
        UncontrolledProviderScope(container: container, child: const LoomApp()),
      );
      await t.pumpAndSettle();
      final AddressBook book = container.read(addressBookProvider(session));
      book.store.phone("dana", "Dana Reyes", const ["tel:+15550001111"]);
      await book.commit();
      await t.pumpAndSettle();

      await t.longPress(find.text("Maya Linden").first);
      await t.pumpAndSettle();
      await t.tap(find.text("More"));
      await t.pumpAndSettle();
      await t.tap(find.text("Combine with…"));
      await t.pumpAndSettle();
      final Finder page = find.byType(ContactLinkPage);
      check(page).findsOne();
      Finder on(String text) =>
          find.descendant(of: page, matching: find.text(text));
      check(on("Linked")).findsOne();
      // Neither the person being combined nor a group is a choice.
      check(on("Maya Linden")).findsNothing();
      check(on("Trip planning")).findsNothing();
      // Someone from the phone's contacts with no chats yet still is.
      check(on("+15550001111")).findsOne();
      await t.tap(on("Sam Ortiz"));
      await t.tap(on("Dana Reyes"));
      await t.pumpAndSettle();
      await t.tap(on("Link (2)"));
      await t.pumpAndSettle();
      check(page).findsNothing();

      final Contact maya = book.cards.singleWhere(
        (p) => p.routes.any((r) => r.roomId == "!imsg"),
      );
      check(maya.routes.map((r) => r.roomId).toSet())
          .deepEquals({"!imsg", "!ig"});
      check(book.handles(maya.id)).contains("tel:+15550001111");
    },
  );

  for (final dialer in [true, false]) {
    testWidgets("Call shows only on a device that can place one ($dialer)", (
      t,
    ) async {
      await t.binding.setSurfaceSize(const Size(420, 860));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final session = _FixtureSession([
        _room("!sms", "Wren Okafor", handles: const ["tel:+15550100200"]),
      ]);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            dialerProvider.overrideWithValue(dialer),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final Contact? card = ref
                    .watch(addressBookProvider(session))
                    .cards
                    .where((c) => c.name == "Wren Okafor")
                    .firstOrNull;
                if (card == null) return const SizedBox.shrink();
                return Conversation(
                  person: card,
                  initialRoom: card.routes.first.roomId,
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      // The chat header, then the contact page it opens.
      check(find.byTooltip("Call")).findsExactly(dialer ? 1 : 0);
      await t.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text("Wren Okafor"),
        ),
      );
      await t.pumpAndSettle();
      check(find.text("Networks")).findsOne();
      check(find.text("Call")).findsExactly(dialer ? 1 : 0);
      check(find.text("Chat")).findsAtLeast(1);
    });
  }

  testWidgets("contact page leaves Call out without a phone number", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = _FixtureSession([
      _room("!dc", "Wren Okafor", network: "discord", lastMessage: "Hello"),
    ]);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final Contact? card = ref
                  .watch(addressBookProvider(session))
                  .cards
                  .where((c) => c.name == "Wren Okafor")
                  .firstOrNull;
              if (card == null) return const SizedBox.shrink();
              return Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => openContactProfile(context, card),
                    child: const Text("Open profile"),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Open profile"));
    await t.pumpAndSettle();
    check(find.text("Wren Okafor")).findsOne();
    check(find.text("Call")).findsNothing();
    check(find.byTooltip("No phone number")).findsNothing();
    // Chat takes the freed width; it also appears in the bento tile.
    check(find.text("Chat")).findsAtLeast(1);
  });

  testWidgets(
    "one background scrolls with the contact page and carries to the screens opened from it",
    (t) async {
      await t.binding.setSurfaceSize(const Size(420, 360));
      addTearDown(() => t.binding.setSurfaceSize(null));

      final session = _FixtureSession([
        _room("!imsg", "Maya Linden", handles: const ["tel:+15552348910"]),
        _room(
          "!ig",
          "Maya H",
          network: "instagram",
          handles: const ["@maya"],
          lastMessage: "Check out this photo",
        ),
      ]);

      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final AddressBook book = ref.watch(
                  addressBookProvider(session),
                );
                final Contact? maya = book.cards
                    .where((c) => c.name == "Maya Linden")
                    .firstOrNull;
                if (maya == null) return const SizedBox.shrink();
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => openContactProfile(context, maya),
                      child: const Text("Open profile"),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("Open profile"));
      await t.pumpAndSettle();

      // The picture a screen paints behind itself, and the colour under it.
      Finder pictureOf(Type page) => find.descendant(
        of: find.byType(page),
        matching: find.byKey(ContactBackdrop.pictureKey),
      );
      Decoration paintOf(Type page) => t
          .widget<DecoratedBox>(
            find.descendant(
              of: pictureOf(page),
              matching: find.byType(DecoratedBox),
            ),
          )
          .decoration;
      void transparentScaffold(Type page) {
        final Scaffold scaffold = t.widget<Scaffold>(
          find.descendant(
            of: find.byType(page),
            matching: find.byType(Scaffold),
          ),
        );
        check(scaffold.backgroundColor).equals(Colors.transparent);
      }

      // On the contact page it moves with the page, one for one.
      final Finder picture = find.byKey(ContactBackdrop.pictureKey);
      check(picture).findsOne();
      final Finder name = find.text("Maya Linden");
      final double pictureTop = t.getTopLeft(picture).dy;
      final double nameTop = t.getTopLeft(name).dy;
      check(pictureTop).equals(0);
      await t.drag(find.text("Networks"), const Offset(0, -90));
      await t.pump();
      final double moved = t.getTopLeft(name).dy - nameTop;
      check(moved).isLessThan(-40);
      check(t.getTopLeft(picture).dy - pictureTop).equals(moved);
      await t.drag(find.text("Networks"), const Offset(0, 400));
      await t.pumpAndSettle();
      check(t.getTopLeft(picture).dy).equals(0);

      final Decoration contactPaint = t
          .widget<DecoratedBox>(
            find.descendant(of: picture, matching: find.byType(DecoratedBox)),
          )
          .decoration;

      // The photo viewer keeps it.
      await t.tap(find.byType(Avatar).first);
      await t.pumpAndSettle();
      check(paintOf(ContactMediaViewer)).equals(contactPaint);
      transparentScaffold(ContactMediaViewer);
      await t.tap(find.byTooltip("Close"));
      await t.pumpAndSettle();

      // So does the details editor.
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      await t.tap(find.text("Edit details"));
      await t.pumpAndSettle();
      check(paintOf(ContactEditPage)).equals(contactPaint);
      transparentScaffold(ContactEditPage);
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();

      // And the networks page.
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      await t.tap(find.text("Manage networks"));
      await t.pumpAndSettle();
      check(paintOf(ContactLinkPage)).equals(contactPaint);
      transparentScaffold(ContactLinkPage);
    },
  );

  testWidgets(
    "chat header opens contact profile on full-header tap, drops multi-route avatar badges, and uses Call + overflow menu",
    (t) async {
      await t.binding.setSurfaceSize(const Size(420, 780));
      addTearDown(() => t.binding.setSurfaceSize(null));

      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      // Inés has 2 routes (Google Chat + Discord) -> multi-route chip bar is shown.
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Conversation(
              person: person,
              initialRoom: person.routes.first.roomId,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      // Header avatar hides overlapping badges when multi-route chip bar is shown.
      final Avatar headerAvatar = t.widget<Avatar>(
        find.descendant(of: find.byType(AppBar), matching: find.byType(Avatar)),
      );
      check(headerAvatar.badges).isFalse();

      // Old tune & (i) buttons are gone; single ⋮ menu contains all actions.
      check(find.byTooltip("Chat settings")).findsNothing();
      check(find.byTooltip("Chat info")).findsNothing();
      check(find.byTooltip("More options")).findsOne();
      // Nobody to call on Google Chat or Discord, so no Call button (#397).
      check(find.byTooltip("Call")).findsNothing();

      // Overflow menu toggles Ghost Mode in-place with zero snackbar.
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      check(find.text("Contact info")).findsNothing();
      check(find.text("Shared media")).findsOne();
      check(find.text("Ghost Mode")).findsOne();
      check(find.text("Chat settings")).findsOne();
      await t.tap(find.text("Ghost Mode"));
      await t.pumpAndSettle();
      check(find.byType(SnackBar)).findsNothing();
      check(find.byType(GhostHeaderPill)).findsOne();

      // Overflow menu opens Shared Media & Chat Settings cleanly.
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      await t.tap(find.text("Shared media"));
      await t.pumpAndSettle();
      check(find.byType(SharedMediaPage)).findsOne();
      await t.pageBack();
      await t.pumpAndSettle();

      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      await t.tap(find.text("Chat settings"));
      await t.pumpAndSettle();
      check(find.byType(RouteSettingsPage)).findsOne();
      await t.pageBack();
      await t.pumpAndSettle();

      // Full-header tap on the avatar inside AppBar opens Contact Profile.
      await t.tap(
        find.descendant(of: find.byType(AppBar), matching: find.byType(Avatar)),
      );
      await t.pumpAndSettle();
      check(find.text("Networks")).findsOne();
    },
  );
}
