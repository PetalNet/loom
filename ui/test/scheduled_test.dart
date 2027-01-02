import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart" show addTearDown, find;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/composer/application/scheduled.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/hold_option.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

class _Device extends MockLoom implements PieceStorage {
  String? saved;
  bool refuse = false;
  bool uncertain = false;
  Completer<void>? stalled;
  final sent = <(String, String)>[];
  @override
  Future<String?> pieceState(String fingerprint, {String? update}) async {
    if (update != null && !refuse) saved = update;
    return saved;
  }

  @override
  Future<void> sendText({required String roomId, required String body}) async {
    sent.add((roomId, body));
    if (uncertain) throw StateError("Disconnected");
    await stalled?.future;
  }
}

class _Host implements ScheduleHost {
  DateTime? next;
  DateTime? issue;
  bool revokeAfterClaim = false;
  int checks = 0;
  late Future<void> Function() trigger;
  @override
  Future<bool> attach(Future<void> Function() wake) async {
    trigger = wake;
    return true;
  }

  @override
  Future<bool> authorized() async => !revokeAfterClaim || ++checks == 1;

  @override
  Future<void> arm(DateTime? at, {required DateTime? issue}) async {
    next = at;
    this.issue = issue;
  }

  @override
  void detach() {}
}

void main() {
  testWidgets("holding Send offers a date without sending the draft", (
    t,
  ) async {
    final device = _Device();
    t.view.physicalSize = const Size(420, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(device)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Remy Diaz").first);
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText).last, "Ship tomorrow");
    await t.pumpAndSettle();
    final HoldOption hold = t.widget(
      find.byWidgetPredicate(
        (w) => w is HoldOption && w.label == "Schedule send",
      ),
    );
    hold.onPick!();
    await t.pumpAndSettle();
    check(find.byType(DatePickerDialog).evaluate()).length.equals(1);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(find.text("Ship tomorrow").evaluate()).isNotEmpty();
    hold.onPick!();
    await t.pumpAndSettle();
    for (final label in ["OK", "OK", "Schedule"]) {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }
    check(find.textContaining("1 scheduled").evaluate()).length.equals(1);
    check(find.text("Ship tomorrow").evaluate()).isEmpty();
    check(device.saved).isNotNull();
    check(device.sent).isEmpty();
  });
  final ScheduledText message = (
    room: "!work:x",
    body: "Check the build",
    at: start.add(const Duration(minutes: 10)),
    claimed: false,
  );
  Future<ScheduledMessages> open(
    _Device device, {
    bool Function()? current,
  }) async {
    final queue = ScheduledMessages(device, current: current ?? () => true);
    await queue.load();
    return queue;
  }

  testWidgets(
    "a restored schedule queues once on the chosen route at the deadline",
    (t) async {
      final device = _Device();
      final ScheduledMessages first = await open(device);
      check(await first.change(add: message)).isTrue();
      first.dispose();
      final ScheduledMessages queue = await open(device);
      addTearDown(queue.dispose);
      await t.pump(const Duration(minutes: 9));
      check(device.sent).isEmpty();
      await t.pump(const Duration(minutes: 1));
      check(device.sent).deepEquals([("!work:x", "Check the build")]);
      check(queue.inRoom(message.room)).isEmpty();
    },
  );
  testWidgets("a cancellation survives reopening", (t) async {
    final device = _Device();
    final ScheduledMessages first = await open(device);
    await first.change(add: message);
    check(await first.change(remove: message)).isTrue();
    first.dispose();
    final ScheduledMessages queue = await open(device);
    addTearDown(queue.dispose);
    await t.pump(const Duration(minutes: 10));
    check(device.sent).isEmpty();
  });
  testWidgets("a missed time requires a new choice", (t) async {
    final device = _Device();
    final ScheduledMessages first = await open(device);
    await first.change(add: message);
    first.dispose();
    await t.pump(const Duration(hours: 2));
    final ScheduledMessages queue = await open(device);
    addTearDown(queue.dispose);
    await t.pump(const Duration(seconds: 1));
    check(ScheduledMessages.missed(message)).isTrue();
    check(device.sent).isEmpty();
    check(queue.inRoom(message.room).single).equals(message);
    final ScheduledText later = (
      room: message.room,
      body: message.body,
      at: start.add(const Duration(hours: 3)),
      claimed: false,
    );
    check(await queue.change(remove: message, add: later)).isTrue();
    await t.pump(const Duration(hours: 1));
    check(device.sent).length.equals(1);
  });
  testWidgets("an ambiguous send cannot repeat on restart", (t) async {
    final device = _Device()..uncertain = true;
    final ScheduledMessages first = await open(device);
    await first.change(add: message);
    await t.pump(const Duration(minutes: 10));
    first.dispose();
    final ScheduledMessages queue = await open(device);
    addTearDown(queue.dispose);
    await t.pump(const Duration(seconds: 1));
    check(device.sent).length.equals(1);
    check(queue.inRoom(message.room).single.claimed).isTrue();
  });
  testWidgets("account switch blocks delivery", (t) async {
    var active = true;
    final device = _Device();
    final ScheduledMessages queue = await open(device, current: () => active);
    addTearDown(queue.dispose);
    check(await queue.change(add: message)).isTrue();
    active = false;
    await t.pump(const Duration(minutes: 10));
    check(device.sent).isEmpty();
  });
  testWidgets("a declined encrypted write never arms a send", (t) async {
    final device = _Device()..refuse = true;
    final ScheduledMessages queue = await open(device);
    addTearDown(queue.dispose);
    check(await queue.change(add: message)).isFalse();
    await t.pump(const Duration(minutes: 10));
    check(device.sent).isEmpty();
  });
  testWidgets(
    "a cold Android wake claims once and advances to the next deadline",
    (t) async {
      final device = _Device();
      final ScheduledMessages first = await open(device);
      final ScheduledText later = (
        room: "!next:x",
        body: "Two",
        at: start.add(const Duration(hours: 1)),
        claimed: false,
      );
      await first.change(add: message);
      await first.change(add: later);
      first.dispose();
      await t.pump(const Duration(minutes: 10));
      final host = _Host();
      final queue = ScheduledMessages(
        device,
        current: () => true,
        host: host,
        background: true,
      );
      addTearDown(queue.dispose);
      await queue.load();
      await Future.wait([host.trigger(), host.trigger()]);
      check(device.sent).deepEquals([("!work:x", "Check the build")]);
      check(host.next).equals(later.at);
      check(host.issue).isNull();
      await queue.change(remove: later);
      check(host.next).isNull();
    },
  );
  testWidgets(
    "a missed device wake reports the deadline and leaves the draft",
    (t) async {
      final device = _Device();
      final host = _Host();
      final queue = ScheduledMessages(
        device,
        current: () => true,
        host: host,
        background: true,
      );
      addTearDown(queue.dispose);
      await queue.load();
      await queue.change(add: message);
      await t.pump(const Duration(minutes: 12));
      await host.trigger();
      check(device.sent).isEmpty();
      check(host.issue).equals(message.at);
      check(queue.inRoom(message.room).single).equals(message);
      await queue.change(remove: message);
      check(host.issue).isNull();
    },
  );
  testWidgets("an uncertain scheduled send immediately asks for review", (
    t,
  ) async {
    final device = _Device()..uncertain = true;
    final host = _Host();
    final queue = ScheduledMessages(device, current: () => true, host: host);
    addTearDown(queue.dispose);
    await queue.load();
    await queue.change(add: message);
    await t.pump(const Duration(minutes: 10));
    check(host.issue).equals(message.at);
    check(host.next).isNull();
    check(queue.inRoom(message.room).single.claimed).isTrue();
    await host.trigger();
    check(device.sent).length.equals(1);
  });
  testWidgets("a different Android login after a claim cannot send", (t) async {
    final device = _Device();
    final host = _Host()..revokeAfterClaim = true;
    final queue = ScheduledMessages(device, current: () => true, host: host);
    addTearDown(queue.dispose);
    await queue.load();
    await queue.change(add: message);
    await t.pump(const Duration(minutes: 10));
    check(device.sent).isEmpty();
    check(queue.inRoom(message.room).single.claimed).isTrue();
  });
  testWidgets(
    "a stalled handoff reports uncertainty and still arms the next send",
    (t) async {
      final device = _Device()..stalled = Completer<void>();
      final host = _Host();
      final queue = ScheduledMessages(device, current: () => true, host: host);
      addTearDown(queue.dispose);
      await queue.load();
      await queue.change(add: message);
      final DateTime later = start.add(const Duration(hours: 1));
      await queue.change(
        add: (room: "!other:x", body: "Later", at: later, claimed: false),
      );
      await t.pump(const Duration(minutes: 10));
      await t.pump(const Duration(seconds: 5));
      check(host.issue).equals(message.at);
      check(host.next).equals(later);
      device.stalled!.complete();
      await t.pump();
      check(queue.inRoom(message.room).single.claimed).isTrue();
      check(device.sent).length.equals(1);
    },
  );
}
