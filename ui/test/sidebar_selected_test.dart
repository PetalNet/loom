import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  testWidgets(
    "2-panel sidebar applies hover highlight to the selected chat row and pin",
    (t) async {
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1220, 850);
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      final session = MockLoom();
      final Contact pinned = session.book.contacts.firstWhere(
        (p) => session.book.pins.contains(p.id),
      );
      final Contact recent = session.book.contacts.firstWhere(
        (p) =>
            !session.book.pins.contains(p.id) &&
            !session.book.folders.containsKey(p.id) &&
            p.kind == Kind.chats,
      );

      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(session),
          child: MaterialApp(home: Shell(session: session)),
        ),
      );
      await t.pumpAndSettle();

      final Color hover = Theme.of(t.element(find.byType(Inbox))).hoverColor;

      Color? rowColor(String id) {
        final Finder row = find.byKey(ValueKey(id));
        // The fill sits still under the swipe, not on the sliding row.
        final Finder fill = find.descendant(
          of: row,
          matching: find.byKey(const ValueKey("row fill")),
        );
        return t.widget<ColoredBox>(fill).color;
      }

      final Finder pin = find.descendant(
        of: find.byKey(ValueKey(pinned.id)),
        matching: find.byType(PinDrag),
      );
      // Nothing selected yet.
      check(rowColor(recent.id)).equals(Colors.transparent);
      check(t.widget<PinDrag>(pin).selected).isFalse();

      // Tap a recent chat in the sidebar -> gets hover fill.
      await t.tap(find.byKey(ValueKey(recent.id)));
      await t.pumpAndSettle();
      check(rowColor(recent.id)).equals(hover);
      check(t.widget<PinDrag>(pin).selected).isFalse();

      // Tap a pinned chat -> pin gets hover fill and recent row clears.
      await t.tap(find.byKey(ValueKey(pinned.id)));
      await t.pumpAndSettle();
      check(rowColor(recent.id)).equals(Colors.transparent);
      final PinDrag pinWidget = t.widget<PinDrag>(pin);
      check(pinWidget.selected).isTrue();
      final Finder pinMaterial = find.descendant(
        of: find.byKey(ValueKey(pinned.id)),
        matching: find.byType(Material),
      );
      check(t.widget<Material>(pinMaterial.first).color).equals(hover);
    },
  );

  testWidgets("2-panel sidebar reflects GoRouter room prop on Shell", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1220, 850);
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final session = MockLoom();
    final Contact recent = session.book.contacts.firstWhere(
      (p) =>
          !session.book.pins.contains(p.id) &&
          !session.book.folders.containsKey(p.id) &&
          p.kind == Kind.chats,
    );

    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Shell(session: session, room: recent.routes.first.roomId),
        ),
      ),
    );
    await t.pumpAndSettle();

    final Color hover = Theme.of(t.element(find.byType(Inbox))).hoverColor;
    final Finder fill = find.descendant(
      of: find.byKey(ValueKey(recent.id)),
      matching: find.byKey(const ValueKey("row fill")),
    );
    check(t.widget<ColoredBox>(fill).color).equals(hover);
  });

  testWidgets("chats open beside the inbox without clashing avatars", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 850);
    addTearDown(t.view.reset);
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    // From a row, then from a pin. The router moves for each, and two heroes
    // with one tag in the page it moves to throw.
    for (final name in ["Remy Diaz", "Theo"]) {
      await t.tap(find.text(name).hitTestable().first);
      await t.pumpAndSettle();
      check(t.takeException(), because: "opening $name").isNull();
      check(find.byType(Inbox).hitTestable()).findsOne();
      check(find.byType(Conversation).hitTestable()).findsOne();
    }
  });

  for (final (layout, size, inboxReadable) in [
    ("beside", const Size(1280, 850), true),
    ("over", const Size(412, 892), false),
  ]) {
    testWidgets("a chat open $layout the inbox "
        "${inboxReadable ? "leaves it to" : "hides it from"} screen readers", (
      t,
    ) async {
      final SemanticsHandle semantics = t.ensureSemantics();
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(MockLoom()),
          child: const LoomApp(),
        ),
      );
      await t.pumpAndSettle();
      final SemanticsFinder row = find.semantics.byLabel(RegExp("Lev Novak"));
      check(row.evaluate()).isNotEmpty();

      await t.tap(find.text("Remy Diaz").hitTestable().first);
      await t.pumpAndSettle();
      check(find.byType(Conversation).hitTestable()).findsOne();
      check(row.evaluate().isNotEmpty).equals(inboxReadable);
      // The conversation itself is readable in both layouts.
      check(find.semantics.byLabel(RegExp("Remy Diaz")).evaluate())
          .isNotEmpty();
      semantics.dispose();
    });
  }

  testWidgets("narrow 1-panel inbox does not highlight rows as selected", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(412, 892);
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final session = MockLoom();

    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: Shell(session: session)),
      ),
    );
    await t.pumpAndSettle();

    for (final SwipeRow row in t.widgetList<SwipeRow>(find.byType(SwipeRow))) {
      final Finder fill = find.descendant(
        of: find.byWidget(row),
        matching: find.byKey(const ValueKey("row fill")),
      );
      check(t.widget<ColoredBox>(fill).color).equals(Colors.transparent);
    }
  });
}
