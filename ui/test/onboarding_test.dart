import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/components/unfold.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart"
    show UpdateNotice;
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/onboarding/application/first_run.dart";
import "package:loom_ui_shell/src/features/onboarding/presentation/onboarding_page.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/presentation/notification_settings.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/application/preferences.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  late SharedPreferences prefs;
  late MockLoom session;
  late ProviderContainer container;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    session = MockLoom();
    container = ProviderContainer(
      overrides: [
        deviceSettingsProvider.overrideWithValue(prefs),
        accountProvider.overrideWithBuild((_, _) => session),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> open(
    WidgetTester t, {
    double text = 1,
    Size size = const Size(384, 832),
  }) async {
    // The view itself, so the page is told this size too, and its bars.
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = const FakeViewPadding(top: 32, bottom: 24);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme(night: true),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const OnboardingGate(child: Text("inbox")),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  void begin() =>
      container.read(firstRunProvider(session.userId()).notifier).begin();
  bool shows(String text) => find.text(text).evaluate().isNotEmpty;
  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.pumpAndSettle();
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  testWidgets(
    "update opens just the new choices and stays dismissed after restart",
    (t) async {
      Future<void> inbox() async {
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: theme(night: true),
              home: Scaffold(body: ListView(children: const [UpdateNotice()])),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await inbox();
      await tap(t, "Loom updated");
      check(shows("What’s new in Loom")).isTrue();
      check(shows(UpdateNote.agents.summary)).isTrue();
      check(shows("Combined or split?")).isFalse();
      await tap(t, "Done");
      await t.pumpWidget(const SizedBox());
      container.invalidate(firstRunProvider);
      await inbox();
      check(shows("Loom updated")).isFalse();
    },
  );

  testWidgets(
    "Matrix has one mode choice and hides diagnostics until requested",
    (t) async {
      const gate = MethodChannel("dev.petalnet.loom/matrix_delivery");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(gate, null));
      var disabled = false;
      messenger.setMockMethodCallHandler(gate, (call) async {
        if (call.method == "globalEnabled") return true;
        if (call.method == "disable") {
          disabled = true;
          return true;
        }
        return {
          "enabled": !disabled,
          "running": !disabled,
          "ready": !disabled,
          "disabled": disabled,
        };
      });
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: theme(night: false),
            home: const Scaffold(
              body: SingleChildScrollView(child: MatrixDeliveryControls()),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      check(shows("Keep Matrix connected")).isFalse();
      check(shows("UnifiedPush registration")).isFalse();
      check(shows("Push only")).isTrue();
      String selected() => t
          .widgetList<SettingsRow>(find.byType(SettingsRow))
          .singleWhere((row) => row.selected == true)
          .title;
      check(selected()).equals("Automatic");
      await tap(t, "Push only");
      check(disabled).isTrue();
      check(selected()).equals("Push only");
      check(shows("Push hasn’t been confirmed recently")).isTrue();
      await tap(t, "Push details");
      check(shows("UnifiedPush registration")).isTrue();
      check(shows("Retry registration")).isTrue();
    },
  );

  testWidgets(
    "setup offers the three Matrix modes when direct connections are allowed",
    (t) async {
      const gate = MethodChannel("dev.petalnet.loom/matrix_delivery");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(gate, null));
      for (final enabled in [true, false]) {
        messenger.setMockMethodCallHandler(
          gate,
          (call) async => call.method == "globalEnabled"
              ? enabled
              : {"pinned": false, "enabled": true},
        );
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              key: ValueKey(enabled),
              theme: theme(night: true),
              home: const Scaffold(body: DeliveryChoices()),
            ),
          ),
        );
        await t.pumpAndSettle();
        check(shows("Automatic")).equals(enabled);
        check(shows("Push only")).equals(enabled);
        check(shows("Always connected")).equals(enabled);
        check(
          find
              .textContaining("Direct connections are paused")
              .evaluate()
              .isNotEmpty,
        ).equals(!enabled);
      }
    },
  );

  testWidgets(
    "closing setup remembers the page and backing up changes the checkpoint",
    (t) async {
      begin();
      await open(t);
      await tap(t, "Next");
      await t.pumpWidget(const SizedBox());
      container.invalidate(firstRunProvider);
      await open(t);
      check(shows("Swipe your inbox")).isTrue();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      container.invalidate(firstRunProvider);
      await open(t);
      check(shows("Combined or split?")).isTrue();
      await tap(t, "Skip");
      check(
        container
            .read(firstRunProvider(session.userId()).notifier)
            .unseen(UpdateNote.values),
      ).isEmpty();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    "existing accounts see only unseen features, independently across upgrades",
    (t) async {
      const List<UpdateNote> notes = UpdateNote.values;
      container.read(firstRunProvider("a").notifier).acknowledge([
        UpdateNote.agents,
      ]);
      container.invalidate(firstRunProvider);
      final FirstRun renewed = container.read(firstRunProvider("a").notifier);
      check(renewed.unseen(notes)).deepEquals([UpdateNote.delivery]);
      check(container.read(firstRunProvider("b").notifier).unseen(notes))
          .deepEquals(notes);
      renewed.acknowledge([UpdateNote.delivery]);
      check(renewed.unseen(notes)).isEmpty();
    },
  );

  testWidgets("an account that was already open is not stopped", (t) async {
    await open(t);
    check(shows("inbox")).isTrue();
  });

  testWidgets("an account from before these choices is not shown them", (
    t,
  ) async {
    await prefs.setBool("onboarding.verify.${session.userId()}.DEVICE", true);
    begin();
    await open(t);
    check(shows("inbox")).isTrue();
  });

  testWidgets("it comes back until it is finished or skipped, then never", (
    t,
  ) async {
    begin();
    await open(t);
    check(shows("Combined or split?")).isTrue();
    // Loom is closed halfway.
    container.invalidate(firstRunProvider);
    await t.pumpAndSettle();
    check(shows("Combined or split?")).isTrue();
    await tap(t, "Skip");
    check(shows("inbox")).isTrue();
    // The same account signs in here again.
    begin();
    container.invalidate(firstRunProvider);
    await t.pumpAndSettle();
    check(shows("inbox")).isTrue();
  });

  testWidgets("Split shows one network at a time, and is saved", (t) async {
    begin();
    await open(t);
    bool visible(String text) =>
        t
            .getSize(
              find
                  .ancestor(of: find.text(text), matching: find.byType(Unfold))
                  .first,
            )
            .height >
        0;
    check(visible("Me! Be ready at eight")).isTrue();
    check(visible("Up past the old mill")).isTrue();
    await tap(t, "Split");
    check(container.read(controlProvider(session)).value("combined", true))
        .isFalse();
    check(visible("Me! Be ready at eight")).isTrue();
    check(shows("Up past the old mill")).isFalse();
    await t.tap(find.bySemanticsLabel("Instagram"));
    await t.pumpAndSettle();
    check(visible("Up past the old mill")).isTrue();
    check(shows("Me! Be ready at eight")).isFalse();
    // The send button answers on the network that is showing.
    await t.tap(find.byTooltip("Send a sample on Instagram"));
    await t.pumpAndSettle();
    check(visible("I'll be ready")).isTrue();
  });

  testWidgets("a picked swipe is saved and works on the sample", (t) async {
    begin();
    await open(t);
    await tap(t, "Next");
    await tap(t, "Swipe right");
    // Every action is on the screen to pick.
    check(shows("None")).isTrue();
    await tap(t, "Pin");
    check(container.read(controlProvider(session)).value("swipe.right", ""))
        .equals("pin");
    await t.drag(find.byType(SwipeRow), const Offset(120, 0));
    await t.pumpAndSettle();
    check(shows("Pinned")).isTrue();
    // Nothing was picked for the other side: it says where to.
    await t.drag(find.byType(SwipeRow), const Offset(-120, 0));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Set up swipe actions"));
    await t.pumpAndSettle();
    check(shows("Pick what this swipe does below")).isTrue();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    "the look applies at once, Back steps back, and the end is the inbox",
    (t) async {
      begin();
      await open(t);
      await tap(t, "Next");
      await tap(t, "Next");
      await tap(t, "Light");
      check(container.read(preferencesProvider).night).isFalse();
      await tap(t, "Device");
      check(container.read(preferencesProvider).system).isTrue();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(shows("Swipe your inbox")).isTrue();
      await tap(t, "Next");
      await tap(t, "Open inbox");
      check(shows("inbox")).isTrue();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets("every step fits large text", (t) async {
    begin();
    await open(t, text: 2);
    await tap(t, "Next");
    await tap(t, "Next");
    check(shows("Open inbox")).isTrue();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  // Short, tall, on its side, unfolded and a tablet.
  for (final size in const [
    Size(360, 640),
    Size(384, 832),
    Size(832, 384),
    Size(673, 841),
    Size(1280, 800),
  ]) {
    testWidgets("every choice shows at $size", (t) async {
      // The test font is far wider than Loom's own.
      await t.runAsync(
        () =>
            (FontLoader(textFamily)..addFont(
                  rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"),
                ))
                .load(),
      );
      begin();
      await open(t, size: size);
      final Rect screen = Offset.zero & size;
      void whole(String label) {
        final Finder f = find.text(label);
        final Rect at = t.getRect(f);
        check(because: label, screen.contains(at.topLeft)).isTrue();
        check(because: label, screen.contains(at.bottomRight)).isTrue();
        // Nothing covers it or cuts it off.
        check(because: label, f.hitTestable().evaluate()).isNotEmpty();
      }

      ["Combined", "Split", "Skip"].forEach(whole);
      await t.tap(find.text("Next"));
      await t.pumpAndSettle();
      ["Swipe right", "Swipe left", "Skip"].forEach(whole);
      await t.tap(find.text("Next"));
      await t.pumpAndSettle();
      ["Light", "Dark", "Device", "Open inbox"].forEach(whole);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
