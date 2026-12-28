import "dart:ui" show CheckedState;

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

/// What was asked of the account, and no account behind it.
class _Account extends MockLoom {
  final forwarded = <(String item, String to)>[];
  final redacted = <String>[];
  final hidden = <String>[];

  /// Chats that refuse, until taken out.
  final refusing = <String>{};

  @override
  Future<void> forward({
    required String roomId,
    required String itemId,
    required String toRoom,
  }) async {
    if (refusing.contains(toRoom)) throw StateError("refused");
    forwarded.add((itemId, toRoom));
  }

  @override
  Future<void> redact({required String roomId, required String itemId}) async =>
      redacted.add(itemId);

  @override
  Future<void> hideForMe({
    required String roomId,
    required String itemId,
  }) async => hidden.add(itemId);
}

void main() {
  late _Account account;
  late String room;

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    account = _Account();
    final Contact theo = account.book.contacts.firstWhere(
      (p) => p.id == "theo",
    );
    room = theo.routes.first.roomId;
    account
      ..post(room, "Bring the seed trays", own: false)
      ..post(room, "And the hose")
      ..post(room, "See you at nine", own: false);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(account)],
        child: MaterialApp(
          home: Conversation(person: theo, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  // In select mode a row takes the tap itself, so its words are not what is
  // hit.
  Finder message(String words) => find.textContaining(words).first;
  final Finder bar = find.byKey(const ValueKey("selection bar"));

  Future<void> menu(WidgetTester t, String words, String action) async {
    await t.longPress(message(words));
    await t.pumpAndSettle();
    await t.tap(find.text("More"));
    await t.pumpAndSettle();
    await t.tap(find.text(action));
    await t.pumpAndSettle();
  }

  Finder chat(String name) => find.descendant(
    of: find.byType(Dialog),
    matching: find.widgetWithText(ListTile, name),
  );

  testWidgets("Forward sends to each chat picked, then closes", (t) async {
    await open(t);
    await menu(t, "seed trays", "Forward");
    check(find.text("Forward to")).findsOne();
    // Nothing to send to yet, so no button.
    check(find.text("Send").hitTestable()).findsNothing();
    final Contact remy = account.book.contacts.firstWhere(
      (p) => p.id == "remy",
    );
    final Contact ash = account.book.contacts.firstWhere((p) => p.id == "ash");
    for (final p in [remy, ash]) {
      await t.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        p.name,
      );
      await t.pumpAndSettle();
      await t.tap(chat(p.name).first);
      await t.pumpAndSettle();
    }
    await t.tap(find.text("Send"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    check(find.text("Forwarded")).findsOne();
    await t.pumpAndSettle(const Duration(seconds: 1));
    check(find.byType(Dialog)).findsNothing();
    check([for (final (_, to) in account.forwarded) to])
        .deepEquals([remy.routes.first.roomId, ash.routes.first.roomId]);
  });

  testWidgets("a chat that refuses is named, and trying again sends it alone", (
    t,
  ) async {
    await open(t);
    await menu(t, "seed trays", "Forward");
    final Contact remy = account.book.contacts.firstWhere(
      (p) => p.id == "remy",
    );
    account.refusing.add(remy.routes.first.roomId);
    await t.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      remy.name,
    );
    await t.pumpAndSettle();
    await t.tap(chat(remy.name).first);
    await t.pumpAndSettle();
    await t.tap(find.text("Send"));
    await t.pumpAndSettle();
    check(find.text("Not forwarded to ${remy.name}.")).findsOne();
    account.refusing.clear();
    await t.tap(find.text("Try again"));
    await t.pumpAndSettle(const Duration(seconds: 1));
    check(account.forwarded.length).equals(1);
    check(find.byType(Dialog)).findsNothing();
  });

  testWidgets("Select ticks messages, and Back and Esc let go of them", (
    t,
  ) async {
    await open(t);
    check(bar).findsNothing();
    await menu(t, "seed trays", "Select");
    check(find.text("1 selected")).findsOne();
    await t.tap(message("the hose"), warnIfMissed: false);
    await t.pumpAndSettle();
    check(find.text("2 selected")).findsOne();
    check(
      t
          .getSemantics(find.bySemanticsLabel(RegExp("Select message")).first)
          .flagsCollection
          .isChecked,
    ).not((it) => it.equals(CheckedState.none));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(bar).findsNothing();
    check(find.byType(Conversation)).findsOne();

    await menu(t, "seed trays", "Select");
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    check(bar).findsNothing();
  });

  testWidgets("the ticked messages are copied with who said them", (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == "Clipboard.setData") {
          copied = (call.arguments as Map<Object?, Object?>)["text"] as String?;
        }
        return null;
      },
    );
    await open(t);
    await menu(t, "seed trays", "Select");
    await t.tap(message("the hose"), warnIfMissed: false);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Copy"));
    await t.pumpAndSettle(const Duration(seconds: 1));
    check(copied).isNotNull()
      ..contains(": Bring the seed trays")
      ..contains("Me: And the hose");
    check(bar).findsNothing();
  });

  testWidgets("Delete removes yours for everyone and others only for you", (
    t,
  ) async {
    await open(t);
    await menu(t, "seed trays", "Select");
    await t.tap(message("the hose"), warnIfMissed: false);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Delete"));
    await t.pumpAndSettle();
    check(find.text("Delete 2 messages?")).findsOne();
    await t.tap(find.text("Delete"));
    await t.pumpAndSettle();
    check(account.redacted.length).equals(1);
    check(account.hidden.length).equals(1);
    check(bar).findsNothing();
  });

  testWidgets("Forward takes all the ticked messages, in their order", (
    t,
  ) async {
    await open(t);
    await menu(t, "at nine", "Select");
    await t.tap(message("seed trays"), warnIfMissed: false);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Forward"));
    await t.pumpAndSettle();
    check(find.text("Forward 2 messages to")).findsOne();
  });

  testWidgets("the hover actions stay away while ticking", (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await open(t);
    final Finder more = find.byIcon(Symbols.more_vert_rounded).hitTestable();
    final Finder reply = find.byTooltip("Reply").hitTestable();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    Future<void> rest(String words) async {
      await mouse.moveTo(t.getCenter(message(words)));
      await t.pump(const Duration(milliseconds: 200));
      await t.pumpAndSettle();
    }

    await rest("seed trays");
    check(reply).findsOne();
    await t.tap(
      find.descendant(
        of: find.ancestor(of: reply, matching: find.byType(Row)).first,
        matching: more,
      ),
    );
    await t.pumpAndSettle();
    // The pill's More opens the menu, which keeps Select under its own More.
    await t.tap(find.text("More"));
    await t.pumpAndSettle();
    await t.tap(find.text("Select"));
    await t.pumpAndSettle();
    check(find.text("1 selected")).findsOne();
    // Not merely unseen: nothing is left for Tab to reach.
    check(find.byTooltip("Reply")).findsNothing();
    await rest("the hose");
    check(reply).findsNothing();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await mouse.moveTo(Offset.zero);
    await rest("the hose");
    check(reply).findsOne();
    debugDefaultTargetPlatformOverride = null;
  });
}
