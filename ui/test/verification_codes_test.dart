import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/codes.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/code_view.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

// #443: sign-in codes in the chat list and the chat. The numbers, services
// and codes here are made up.
const MockCode _fresh = (
  number: "+1 555 0142",
  body: "Your Fernhill verification code is 482913. It expires in 10 minutes.",
  ago: Duration(minutes: 3),
);
const MockCode _old = (
  number: "55501",
  body: "731405 is your Tidepool sign-in code. Don't share it.",
  ago: Duration(days: 2),
);
const _freshRoom = "!sms-15550142:example.org";

void main() {
  late List<String> clipboard;

  Future<MockLoom> open(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    clipboard = [];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == "Clipboard.setData") {
          clipboard.add((call.arguments as Map)["text"] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final session = MockLoom(codes: const [_fresh, _old]);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          // The app's root watches for arriving codes; so does this one.
          home: Consumer(
            builder: (_, ref, child) {
              ref.watch(codeArrivalsProvider(session));
              return child!;
            },
            child: const Inbox(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  ProviderContainer scope(WidgetTester t) =>
      ProviderScope.containerOf(t.element(find.byType(MaterialApp)));

  /// Copies the list's code by hand, which lets that chat's next ones copy
  /// themselves, and forgets what was copied.
  Future<void> useOne(WidgetTester t) async {
    await t.tap(find.byType(CodeChip).first);
    await t.pumpAndSettle(const Duration(seconds: 3));
    clipboard.clear();
  }

  Future<void> show(WidgetTester t, String view) async {
    await t.tap(find.byType(InboxViewSwitcher));
    await t.pumpAndSettle();
    await t.tap(find.text(view).last);
    await t.pumpAndSettle();
  }

  testWidgets("a code leads its preview, and a tap copies it without "
      "opening the chat", (t) async {
    await open(t);
    check(find.text("+1 555 0142")).findsOne();
    check(find.byType(CodeChip)).findsOne();
    check(find.text("482 913")).findsOne();

    final Finder tick = find.descendant(
      of: find.byType(CodeChip),
      matching: find.byIcon(Symbols.check_rounded),
    );
    check(tick).findsNothing();
    await t.tap(find.byType(CodeChip));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    check(clipboard).deepEquals(["482913"]);
    // Still the list: no chat opened, and the chip says it copied.
    check(find.byType(InboxViewSwitcher)).findsOne();
    check(find.byType(TextField)).findsNothing();
    check(tick).findsOne();
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    check(tick).findsNothing();
  });

  testWidgets("a code older than a day leaves Recent and waits in Codes", (
    t,
  ) async {
    await open(t);
    check(find.text("55501")).findsNothing();

    await show(t, "Codes");
    check(find.text("55501")).findsOne();
    check(find.text("731 405")).findsOne();
    // The new one is a code too, and is still in Recent as well.
    check(find.text("+1 555 0142")).findsOne();
    check(find.text("Milo Reyes")).findsNothing();
  });

  testWidgets("the chat shows the code with its message one tap away", (
    t,
  ) async {
    await open(t);
    await t.tap(find.text("+1 555 0142"));
    await t.pumpAndSettle();

    check(find.byType(CodeBody)).findsOne();
    check(find.textContaining("It expires in 10 minutes")).findsNothing();
    await t.tap(find.byTooltip("Show message"));
    await t.pumpAndSettle();
    check(find.textContaining("It expires in 10 minutes")).findsOne();
    await t.tap(find.byTooltip("Hide message"));
    await t.pumpAndSettle();
    check(find.textContaining("It expires in 10 minutes")).findsNothing();
  });

  testWidgets("copying a code from a number with no name offers to save "
      "the sender, and saves only on Save", (t) async {
    final MockLoom session = await open(t);
    await t.tap(find.text("+1 555 0142"));
    await t.pumpAndSettle();
    check(find.text("Save sender as Fernhill?")).findsNothing();

    await t.tap(
      find.descendant(
        of: find.byType(CodeBody),
        matching: find.byType(CodeChip),
      ),
    );
    await t.pumpAndSettle(const Duration(seconds: 3));
    check(clipboard).deepEquals(["482913"]);
    check(find.text("Save sender as Fernhill?")).findsOne();
    final AddressBook book = scope(t).read(addressBookProvider(session));
    check(book.store.saved("15550142")).isFalse();

    await t.tap(find.widgetWithText(FilledButton, "Save"));
    await t.pumpAndSettle();
    check(find.text("Save sender as Fernhill?")).findsNothing();
    check(book.store.saved("15550142")).isTrue();
    check(book.store.get("name/15550142")).equals("Fernhill");
  });

  testWidgets("Not now is remembered for that chat", (t) async {
    final MockLoom session = await open(t);
    await t.tap(find.text("+1 555 0142"));
    await t.pumpAndSettle();
    final Finder chip = find.descendant(
      of: find.byType(CodeBody),
      matching: find.byType(CodeChip),
    );
    await t.tap(chip);
    await t.pumpAndSettle(const Duration(seconds: 3));
    await t.tap(find.byTooltip("Not now"));
    await t.pumpAndSettle();
    check(find.text("Save sender as Fernhill?")).findsNothing();
    check(scope(t).read(addressBookProvider(session)).store.saved("15550142"))
        .isFalse();
    // The code still copies, and the question is not asked again.
    await t.tap(chip);
    await t.pumpAndSettle(const Duration(seconds: 3));
    check(clipboard).deepEquals(["482913", "482913"]);
    check(find.text("Save sender as Fernhill?")).findsNothing();
  });

  testWidgets("a code is copied on arrival only once Settings say so", (
    t,
  ) async {
    final MockLoom session = await open(t);
    await useOne(t);
    check(scope(t).read(autoCopyCodesProvider)).isFalse();
    session.receive(
      _freshRoom,
      "Your Fernhill verification code is 660218.",
      clock.now(),
    );
    await t.pumpAndSettle();
    check(clipboard).isEmpty();

    await scope(t).read(autoCopyCodesProvider.notifier).turn(on: true);
    session.receive(_freshRoom, "On our way!", clock.now());
    await t.pumpAndSettle();
    check(clipboard).isEmpty();
    session.receive(
      _freshRoom,
      "Your Fernhill verification code is 904417.",
      clock.now(),
    );
    await t.pumpAndSettle();
    check(clipboard).deepEquals(["904417"]);
    // An old code that only now syncs is left alone.
    session.receive(
      _freshRoom,
      "Your Fernhill verification code is 118530.",
      clock.now().subtract(const Duration(hours: 1)),
    );
    await t.pumpAndSettle();
    check(clipboard).deepEquals(["904417"]);
  });

  testWidgets("a code copied on arrival leaves no suggestion: only a tap "
      "says the code was used", (t) async {
    final MockLoom session = await open(t);
    await useOne(t);
    // The question that copy left is answered, but not turned down.
    await scope(t)
        .read(codeSendersProvider.notifier)
        .settle(_freshRoom, declined: false);
    await scope(t).read(autoCopyCodesProvider.notifier).turn(on: true);
    session.receive(
      _freshRoom,
      "Your Fernhill verification code is 904417.",
      clock.now(),
    );
    await t.pumpAndSettle();
    check(clipboard).deepEquals(["904417"]);
    check(scope(t).read(codeSendersProvider).isEmpty).isTrue();

    await t.tap(find.text("+1 555 0142"));
    await t.pumpAndSettle();
    check(find.text("Save sender as Fernhill?")).findsNothing();
    // The chat holds the code it opened with and, first, the one that
    // arrived.
    await t.tap(
      find
          .descendant(
            of: find.byType(CodeBody),
            matching: find.byType(CodeChip),
          )
          .first,
    );
    await t.pumpAndSettle(const Duration(seconds: 3));
    check(clipboard).deepEquals(["904417", "904417"]);
    check(find.text("Save sender as Fernhill?")).findsOne();
  });

  testWidgets("nobody can write to the clipboard by sending a code: only a "
      "chat the user copied one from can", (t) async {
    final MockLoom session = await open(t);
    await scope(t).read(autoCopyCodesProvider.notifier).turn(on: true);
    Future<void> arrives(String room, String body) async {
      session.receive(room, body, clock.now());
      await t.pumpAndSettle();
    }

    const code = "Your Fernhill verification code is 904417.";
    // A number the user has never taken a code from, and a friend.
    await arrives(_freshRoom, code);
    final String milo = session.book.contacts
        .singleWhere((p) => p.name == "Milo Reyes")
        .routes
        .first
        .roomId;
    await arrives(milo, code);
    check(clipboard).isEmpty();

    await useOne(t);
    check(scope(t).read(codeSendersProvider.notifier).used(milo)).isFalse();
  });

  testWidgets("a code is copied though a newer message came with it", (
    t,
  ) async {
    final MockLoom session = await open(t);
    await useOne(t);
    await scope(t).read(autoCopyCodesProvider.notifier).turn(on: true);
    final DateTime now = clock.now();
    final String milo = session.book.contacts
        .singleWhere((p) => p.name == "Milo Reyes")
        .routes
        .first
        .roomId;
    // Both land in one update of the room list.
    session
      ..receive(
        _freshRoom,
        "Your Fernhill verification code is 904417.",
        now.subtract(const Duration(seconds: 1)),
      )
      ..receive(milo, "On our way!", now);
    await t.pumpAndSettle();
    check(clipboard).deepEquals(["904417"]);
  });

  testWidgets("a name somebody here already has is never offered", (t) async {
    final MockLoom session = await open(t);
    session.receive(
      _freshRoom,
      "[Milo Reyes] Your verification code is 904417.",
      clock.now(),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("+1 555 0142"));
    await t.pumpAndSettle();
    await t.tap(
      find
          .descendant(
            of: find.byType(CodeBody),
            matching: find.byType(CodeChip),
          )
          .first,
    );
    await t.pumpAndSettle(const Duration(seconds: 3));
    check(clipboard).deepEquals(["904417"]);
    check(scope(t).read(codeSendersProvider).unlock)
        .deepEquals({_freshRoom: "Milo Reyes"});
    check(find.textContaining("Save sender as")).findsNothing();
  });

  testWidgets("a Save that fails says so and can be tried again", (t) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(codes: const [_fresh]);
    final senders = _BrokenSenders();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          codeSendersProvider.overrideWith(() => senders),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SaveSenderSuggestion(
              person: session.book.contacts.singleWhere(
                (p) => p.name == "+1 555 0142",
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, "Save"));
    await t.pump();
    check(find.text("Couldn't save. Try again.")).findsOne();
    check(senders._tries).equals(1);
    await t.tap(find.widgetWithText(FilledButton, "Save"));
    await t.pump();
    check(senders._tries).equals(2);
  });

  testWidgets("a friend's message with a number in it is a message", (t) async {
    final MockLoom session = await open(t);
    await useOne(t);
    await scope(t).read(autoCopyCodesProvider.notifier).turn(on: true);
    session.receive(_freshRoom, "Here's your door code: 4821", clock.now());
    await t.pumpAndSettle();
    check(clipboard).isEmpty();
    check(find.text("Here's your door code: 4821")).findsOne();
    await t.tap(find.text("+1 555 0142"));
    await t.pumpAndSettle();
    check(find.text("Here's your door code: 4821")).findsOne();
  });
}

/// Settling always fails, as when the device's storage is unavailable.
class _BrokenSenders extends CodeSenders {
  int _tries = 0;

  @override
  IMap<String, String> build() => const IMapConst({_freshRoom: "Fernhill"});

  @override
  Future<void> settle(String roomId, {required bool declined}) async {
    _tries++;
    throw StateError("storage");
  }
}
