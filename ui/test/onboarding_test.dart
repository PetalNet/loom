import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/unfold.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/onboarding/application/first_run.dart";
import "package:loom_ui_shell/src/features/onboarding/presentation/onboarding_page.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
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

  Future<void> open(WidgetTester t, {double text = 1}) async {
    await t.binding.setSurfaceSize(const Size(384, 832));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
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
    await tap(t, "Instagram");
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
    // Swipe right is the first of the two.
    final Finder pin = find.widgetWithText(ChoiceChip, "Pin").first;
    await t.ensureVisible(pin);
    await t.pumpAndSettle();
    await t.tap(pin);
    await t.pumpAndSettle();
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
}
