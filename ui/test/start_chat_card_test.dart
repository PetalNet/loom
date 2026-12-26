import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/people/presentation/start_chat_card.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

NewChatTarget _target(String recipient, {String sender = "+15550100001"}) => (
  service: Network.imessage,
  sender: sender,
  recipient: recipient,
  begin: () async => null,
  release: () {},
);

Future<List<NewChatTarget>> _pump(
  WidgetTester t,
  List<NewChatTarget> targets,
) async {
  final started = <NewChatTarget>[];
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StartChatCard(targets: targets, onStart: started.add),
      ),
    ),
  );
  return started;
}

void main() {
  testWidgets("a network with one address starts straight away", (t) async {
    final NewChatTarget only = _target("+15550100002");
    final List<NewChatTarget> started = await _pump(t, [only]);

    await t.tap(find.text("iMessage"));
    await t.pumpAndSettle();
    check(find.byType(SimpleDialog)).findsNothing();
    check(started).deepEquals([only]);
  });

  testWidgets("a network is listed once and asks which address to use", (
    t,
  ) async {
    final NewChatTarget phone = _target("+15550100002");
    final NewChatTarget email = _target("remy@example.org");
    final List<NewChatTarget> started = await _pump(t, [phone, email]);

    check(find.text("iMessage")).findsOne();
    await t.tap(find.text("iMessage"));
    await t.pumpAndSettle();
    check(started).isEmpty();
    check(find.text("+15550100002")).findsOne();
    // One sending address, so there is nothing to tell apart.
    check(find.textContaining("From ")).findsNothing();

    await t.tap(find.text("remy@example.org"));
    await t.pumpAndSettle();
    check(find.byType(SimpleDialog)).findsNothing();
    check(started).deepEquals([email]);
  });

  testWidgets("the sending address is shown when there is more than one", (
    t,
  ) async {
    await _pump(t, [
      _target("+15550100002"),
      _target("+15550100002", sender: "me@example.org"),
    ]);

    await t.tap(find.text("iMessage"));
    await t.pumpAndSettle();
    check(find.text("From +15550100001")).findsOne();
    check(find.text("From me@example.org")).findsOne();
  });
}
