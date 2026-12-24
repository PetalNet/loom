import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/people/presentation/call_menu.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _launcher = MethodChannel("plugins.flutter.io/url_launcher");

/// Every address handed to the phone's dialer during a test.
List<String> _dialled(WidgetTester t) {
  final calls = <String>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_launcher, (
    call,
  ) async {
    if (call.method == "launch") {
      calls.add((call.arguments as Map)["url"] as String);
    }
    return true;
  });
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _launcher,
      null,
    ),
  );
  return calls;
}

Widget _host(IList<CallOption> options) => MaterialApp(
  home: Scaffold(
    appBar: AppBar(
      actions: [
        CallMenu(
          options: options,
          builder: (_, call) => IconButton(
            tooltip: "Call",
            icon: const Icon(Icons.call),
            onPressed: call,
          ),
        ),
      ],
    ),
  ),
);

void main() {
  test("one call per phone number, the network in use first", () {
    const routes = <Endpoint>[
      Endpoint(
        roomId: "!sms",
        network: Network.messages,
        handle: "tel:+15550100200",
      ),
      Endpoint(roomId: "!dc", network: Network.discord, handle: "wren#0042"),
      Endpoint(
        roomId: "!wa",
        network: Network.whatsapp,
        handle: "tel:+15550100300",
      ),
    ];
    final IList<CallOption> all = callOptions(
      dialer: true,
      handles: const ["tel:+1 (555) 010-0200", "mailto:wren@example.org"],
      routes: routes,
      labels: const {"tel:+15550100200": "work"},
    );
    check(all.map((o) => o.uri).toList())
        .deepEquals(["tel:+1 (555) 010-0200", "tel:+15550100300"]);
    check(all.first.number).equals("+1 (555) 010-0200");
    check(all.map((o) => o.label).toList()).deepEquals(["Work", "Mobile"]);

    final IList<CallOption> inChat = callOptions(
      dialer: true,
      handles: const ["tel:+1 (555) 010-0200"],
      routes: routes,
      current: const ["tel:+15550100300"],
    );
    check(inChat.first.uri).equals("tel:+15550100300");
    check(inChat).length.equals(2);
  });

  test("nobody to call without a phone number", () {
    check(
      callOptions(
        dialer: true,
        handles: const ["mailto:wren@example.org", "discord:wren"],
        routes: const [
          Endpoint(
            roomId: "!dc",
            network: Network.discord,
            handle: "wren#0042",
          ),
        ],
      ),
    ).isEmpty();
  });

  test("nobody to call on a device with nothing to call with", () {
    check(
      callOptions(
        dialer: false,
        handles: const ["tel:+15550100200"],
        routes: const [
          Endpoint(
            roomId: "!sms",
            network: Network.messages,
            handle: "tel:+15550100300",
          ),
        ],
      ),
    ).isEmpty();
  });

  testWidgets("the device is asked whether anything answers a number", (
    t,
  ) async {
    final asked = <String>[];
    var answer = true;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_launcher, (
      call,
    ) async {
      if (call.method != "canLaunch") throw StateError("no launcher");
      asked.add((call.arguments as Map)["url"] as String);
      return answer;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _launcher,
        null,
      ),
    );
    check(await findDialer()).isTrue();
    check(asked.single).startsWith("tel:");
    answer = false;
    check(await findDialer()).isFalse();
    // A launcher that fails outright counts as no dialer.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _launcher,
      (_) async => throw StateError("no launcher"),
    );
    check(await findDialer()).isFalse();
  });

  testWidgets("a dialer that refuses the number raises nothing", (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _launcher,
      (_) async => throw StateError("no launcher"),
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _launcher,
        null,
      ),
    );
    await t.pumpWidget(
      _host(
        const IListConst([
          (uri: "tel:+15550100200", number: "+15550100200", label: "Mobile"),
        ]),
      ),
    );
    await t.tap(find.byTooltip("Call"));
    await t.pumpAndSettle();
    check(t.takeException()).isNull();
  });

  testWidgets("no call control when nothing can be called", (t) async {
    await t.pumpWidget(_host(const IListConst([])));
    check(find.byTooltip("Call")).findsNothing();
    check(find.byType(IconButton)).findsNothing();
  });

  testWidgets("one number goes straight to the dialer", (t) async {
    final List<String> dialled = _dialled(t);
    await t.pumpWidget(
      _host(
        const IListConst([
          (uri: "tel:+15550100200", number: "+15550100200", label: "Mobile"),
        ]),
      ),
    );
    await t.tap(find.byTooltip("Call"));
    await t.pump();
    check(dialled).deepEquals(["tel:+15550100200"]);
    check(find.byType(MenuItemButton)).findsNothing();
  });

  testWidgets("several numbers open the picker on the press itself", (t) async {
    final List<String> dialled = _dialled(t);
    await t.pumpWidget(
      _host(
        const IListConst([
          (uri: "tel:+15550100300", number: "+15550100300", label: "Mobile"),
          (uri: "tel:+15550100200", number: "+15550100200", label: "Work"),
        ]),
      ),
    );
    await t.tap(find.byTooltip("Call"));
    // One frame, no settling: the picker is there with nothing dialled yet.
    await t.pump();
    check(dialled).isEmpty();
    check(find.byType(MenuItemButton)).findsExactly(2);
    check(find.text("+15550100300")).findsOne();
    check(find.text("Work")).findsOne();
    check(t.getTopLeft(find.text("+15550100300")).dy)
        .isLessThan(t.getTopLeft(find.text("+15550100200")).dy);

    await t.tap(find.text("+15550100200"));
    await t.pump();
    check(dialled).deepEquals(["tel:+15550100200"]);
    await t.pumpAndSettle();
    check(find.byType(MenuItemButton)).findsNothing();
  });
}
