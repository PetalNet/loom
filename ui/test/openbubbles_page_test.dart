import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/local_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";

import "transcripts_fake.dart";

void main() {
  const picker = MethodChannel("dev.petalnet.loom/engine_file");
  const channel = MethodChannel("dev.petalnet.loom/local_imessage");
  final Finder connect = find.text("Set up or reconnect iMessage");
  final Finder pick = find.text("Import OpenBubbles 1.15.0");

  testWidgets(
    "signed-out users cannot access local settings or start the engine",
    (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => null),
            openBubblesProvider.overrideWith(
              (_) => throw StateError("engine accessed"),
            ),
          ],
          child: const MaterialApp(home: LocalIMessagePage()),
        ),
      );
      await t.pumpAndSettle();
      check(find.text("Import chat backup")).findsNothing();
      check(connect).findsNothing();
      check(t.takeException()).isNull();
    },
  );

  Future<void> open(
    WidgetTester t,
    Future<Object?> Function(MethodCall) engine,
  ) async {
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(channel, null)
        ..setMockMethodCallHandler(picker, null);
    });
    messenger.setMockMethodCallHandler(picker, engine);
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: const MaterialApp(home: LocalIMessagePage()),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Import chat backup")).findsOne();
  }

  testWidgets(
    "an installed verified engine enables setup without picking again",
    (t) async {
      final calls = <String>[];
      await open(t, (call) async {
        calls.add(call.method);
        return "ready";
      });
      check(calls).deepEquals(["status"]);
      check(connect).findsOne();
      check(pick).findsNothing();
    },
  );

  testWidgets("unsupported phones can still read backups", (t) async {
    await open(t, (_) async => "unsupported");
    check(pick).findsNothing();
    check(connect).findsNothing();
    check(find.textContaining("ARM64")).findsOne();
  });
  for (final (code, help) in [
    ("wrong_version", "different version"),
    ("missing_arm64_split", "full split bundle"),
    ("unsafe_archive", "archive safely"),
    ("engine_unavailable", "local storage"),
  ]) {
    testWidgets("archive picker explains $code and stays locked", (t) async {
      await open(t, (call) async {
        if (call.method == "status") return "missing";
        throw PlatformException(code: code, message: "private path");
      });
      await t.tap(pick);
      await t.pumpAndSettle();
      check(find.textContaining(help)).findsOne();
      check(find.textContaining("private path")).findsNothing();
      check(connect).findsNothing();
    });
  }

  testWidgets("cancellation leaves setup locked without an error", (t) async {
    final calls = <String>[];
    await open(t, (call) async {
      calls.add(call.method);
      return call.method == "status" ? "missing" : false;
    });
    await t.tap(pick);
    await t.pumpAndSettle();
    check(calls).deepEquals(["status", "import"]);
    check(pick).findsOne();
    check(connect).findsNothing();
    check(find.textContaining("couldn’t")).findsNothing();
    check(find.text("Import chat backup")).findsOne();
  });

  testWidgets("rejects mismatched files and hides native error details", (
    t,
  ) async {
    await open(t, (call) async {
      if (call.method == "status") return "missing";
      throw PlatformException(
        code: "wrong_engine",
        message: "private source path",
      );
    });
    check(find.textContaining("OpenBubbles-1.15.0-arm64.loomengine"))
        .findsOne();
    await t.tap(pick);
    await t.pumpAndSettle();
    check(find.textContaining("doesn’t match")).findsOne();
    check(find.textContaining("private source path")).findsNothing();
    check(pick).findsOne();
    check(connect).findsNothing();
    check(find.text("Import chat backup")).findsOne();
  });

  testWidgets("an unsafe saved engine can be replaced without starting it", (
    t,
  ) async {
    var imported = false;
    await open(t, (call) async {
      if (call.method == "import") return imported = true;
      return imported ? "ready" : "unsafe";
    });
    check(find.textContaining("unexpected size or permissions")).findsOne();
    check(connect).findsNothing();
    await t.tap(pick);
    await t.pumpAndSettle();
    check(connect).findsOne();
    check(find.textContaining("unexpected size or permissions")).findsNothing();
  });

  testWidgets("a successful picker result alone cannot enable setup", (
    t,
  ) async {
    await open(t, (call) async => call.method == "status" ? "missing" : true);
    await t.tap(pick);
    await t.pumpAndSettle();
    check(find.textContaining("couldn’t verify")).findsOne();
    check(connect).findsNothing();
  });

  testWidgets("re-register asks the live login once without fresh sign-in", (
    t,
  ) async {
    const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      alerts,
      (_) async => {"background": false},
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        alerts,
        null,
      ),
    );
    final calls = <Wire>[];
    final String scope = "a" * 32;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      final action = jsonDecode(call.arguments as String) as Wire;
      calls.add(action);
      return jsonEncode({
        "stage": "registered",
        "connected": true,
        "handles": ["mailto:me@example.org"],
        "historyScope": scope,
      });
    });
    await open(t, (_) async => "ready");
    await t.tap(connect);
    await t.pump();
    await t.pump();
    final Finder button = find.text("Re-register iMessage");
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pump();
    await t.pump();
    check(calls.where((action) => action["type"] != "poll").toList())
        .deepEquals([
          {"type": "restore"},
          {"type": "reregister", "login": scope},
        ]);
    check(find.text("Connected on this phone")).findsOne();
  });

  testWidgets(
    "engine import and verification never start the worker until setup",
    (t) async {
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        final action = jsonDecode(call.arguments as String) as Wire;
        calls.add(action["type"]! as String);
        return switch (action["type"]) {
          "restore" => '{"stage":"needs_hardware"}',
          "configure" => '{"stage":"needs_login"}',
          "stop" => '{"stage":"stopped"}',
          _ => throw StateError("Unexpected live request"),
        };
      });
      final engineCalls = <String>[];
      await open(t, (call) async {
        engineCalls.add(call.method);
        if (call.method == "import") return true;
        return engineCalls.contains("import") ? "ready" : "missing";
      });
      check(connect).findsNothing();
      await t.tap(pick);
      await t.pumpAndSettle();
      check(engineCalls).deepEquals(["status", "import", "status"]);
      check(calls).isEmpty();
      check(connect).findsOne();
      await t.tap(connect);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), "invalid");
      await t.tap(find.text("Use this Mac"));
      await t.pumpAndSettle();
      check(calls).deepEquals(["restore"]);
      final String synthetic = base64Encode([
        ...ascii.encode("OABS"),
        0,
        10,
        8,
        18,
        6,
        1,
        2,
        3,
        4,
        5,
        6,
      ]);
      await t.enterText(find.byType(TextField), synthetic);
      await t.tap(find.text("Use this Mac"));
      await t.pumpAndSettle();
      check(find.text("Apple Account")).findsOne();
      check(calls).deepEquals(["restore", "configure"]);
      await t.tap(find.text("Stop connection"));
      await t.pumpAndSettle();
      check(calls.last).equals("stop");
    },
  );

  group("signing out of just iMessage", () {
    final Finder row = find.text("Sign out of iMessage");
    const stuck = "iMessage is still on this phone";
    late List<String> calls;
    late bool saved;
    late bool erases;
    late Completer<void>? hold;

    Future<OpenBubblesNetwork> page(
      WidgetTester t, {
      String engine = "ready",
      bool local = true,
      Transcripts? transcripts,
    }) async {
      MediaDrafts.reset();
      HistoryStore.reset();
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
      final handlers = <String, Future<Object?> Function(MethodCall)>{
        "local_imessage": (call) async {
          if (call.method == "hasData") return saved;
          if (call.method == "signOut") {
            calls.add("signOut");
            await hold?.future;
            if (!erases) throw PlatformException(code: "erase_failed");
            saved = false;
            return true;
          }
          if (call.method != "request") return false;
          final request = jsonDecode(call.arguments as String) as Wire;
          calls.add(request["type"]! as String);
          await hold?.future;
          return request["type"] == "configure"
              ? '{"stage":"needs_login"}'
              : '{"stage":"needs_hardware"}';
        },
        "engine_file": (call) async {
          if (call.method != "status") calls.add("engine.${call.method}");
          return engine;
        },
        "openbubbles_history": (_) async => null,
        "imessage_alerts": (_) async => <String, Object?>{"background": false},
      };
      for (final MapEntry(:key, :value) in handlers.entries) {
        final channel = MethodChannel("dev.petalnet.loom/$key");
        messenger.setMockMethodCallHandler(channel, value);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      // The whole page at once, as its list only builds what is near.
      t.view
        ..physicalSize = const Size(800, 3000)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => MockLoom()),
            cacheStorageProvider.overrideWithValue(null),
            localIMessageProvider.overrideWithValue(local),
            openBubblesProvider.overrideWithValue(network),
            transcriptsProvider.overrideWithValue(transcripts),
          ],
          child: const MaterialApp(home: LocalIMessagePage()),
        ),
      );
      await t.pumpAndSettle();
      return network;
    }

    setUp(() {
      calls = [];
      saved = true;
      erases = true;
      hold = null;
    });

    Future<void> confirm(WidgetTester t) async {
      await t.tap(row);
      await t.pumpAndSettle();
      await t.tap(find.text("Sign out"));
    }

    testWidgets("is not offered with nothing saved, or without iMessage", (
      t,
    ) async {
      saved = false;
      await page(t);
      check(row).findsNothing();
      check(calls).isEmpty();
      saved = true;
      await t.pumpWidget(const SizedBox());
      await page(t, local: false);
      check(row).findsNothing();
    });

    testWidgets("is not offered for setup alone", (t) async {
      saved = false;
      final OpenBubblesNetwork network = await page(t);
      await t.tap(connect);
      await t.pumpAndSettle();
      check(network.stage).equals("needs_hardware");
      check(row).findsNothing();
      // The phone is asked again as setup goes on.
      saved = true;
      await network.request("configure");
      await t.pumpAndSettle();
      check(network.stage).equals("needs_login");
      check(row).findsOne();
    });

    testWidgets("removes the transcripts of its voice notes", (t) async {
      final FakeSpeech speech = await FakeSpeech.create(
        saved: {"a" * 64: "saved"},
      );
      addTearDown(speech.transcripts.dispose);
      await page(t, transcripts: speech.transcripts);
      await t.tap(row);
      await t.pumpAndSettle();
      check(find.textContaining("Voice note transcripts are removed too"))
          .findsOne();
      check(speech.saved).isNotEmpty();
      await t.tap(find.text("Sign out"));
      await t.pumpAndSettle();
      check(speech.saved).isEmpty();
      check(calls).deepEquals(["signOut"]);
      check(row).findsNothing();
    });

    testWidgets("says transcripts go even while they are off", (t) async {
      final FakeSpeech speech = await FakeSpeech.create(
        on: false,
        saved: {"a" * 64: "saved"},
      );
      addTearDown(speech.transcripts.dispose);
      await page(t, transcripts: speech.transcripts);
      await t.tap(row);
      await t.pumpAndSettle();
      check(find.textContaining("including those of your Matrix chats"))
          .findsOne();
    });

    testWidgets("says nothing of transcripts when there are none", (t) async {
      final FakeSpeech speech = await FakeSpeech.create();
      addTearDown(speech.transcripts.dispose);
      await page(t, transcripts: speech.transcripts);
      await t.tap(row);
      await t.pumpAndSettle();
      check(find.textContaining("ranscripts")).findsNothing();
    });

    testWidgets("keeps transcripts when the erase fails", (t) async {
      final FakeSpeech speech = await FakeSpeech.create(
        saved: {"a" * 64: "saved"},
      );
      addTearDown(speech.transcripts.dispose);
      erases = false;
      await page(t, transcripts: speech.transcripts);
      await confirm(t);
      await t.pumpAndSettle();
      check(find.textContaining(stuck)).findsOne();
      check(speech.saved).isNotEmpty();
    });

    testWidgets("says so when only the transcripts are left", (t) async {
      final FakeSpeech speech =
          await FakeSpeech.create(saved: {"a" * 64: "saved"})
            ..stuck = true;
      addTearDown(speech.transcripts.dispose);
      await page(t, transcripts: speech.transcripts);
      await confirm(t);
      await t.pumpAndSettle();
      check(find.textContaining("transcripts are still on this phone"))
          .findsOne();
      speech.stuck = false;
      await confirm(t);
      await t.pumpAndSettle();
      check(speech.saved).isEmpty();
      check(row).findsNothing();
    });

    testWidgets("can finish once transcripts could not be deleted", (t) async {
      final FakeSpeech speech =
          await FakeSpeech.create(saved: {"a" * 64: "saved"})
            ..stuck = true;
      addTearDown(speech.transcripts.dispose);
      await page(t, transcripts: speech.transcripts);
      await confirm(t);
      await t.pumpAndSettle();
      // The page is left and opened again.
      await t.pumpWidget(const SizedBox());
      await page(t, transcripts: speech.transcripts);
      check(row).findsOne();
      check(find.textContaining("transcripts are still on this phone"))
          .findsOne();
      speech.stuck = false;
      await confirm(t);
      await t.pumpAndSettle();
      check(speech.saved).isEmpty();
      check(row).findsNothing();
    });

    testWidgets("asks again about a transcript made meanwhile", (t) async {
      final FakeSpeech speech = await FakeSpeech.create();
      addTearDown(speech.transcripts.dispose);
      await page(t, transcripts: speech.transcripts);
      await t.tap(row);
      await t.pumpAndSettle();
      speech.saved["a" * 64] = "saved";
      await t.tap(find.text("Sign out"));
      await t.pumpAndSettle();
      check(calls).isEmpty();
      check(speech.saved).isNotEmpty();
      check(find.textContaining("transcripts are removed too")).findsOne();
      await t.tap(find.text("Sign out"));
      await t.pumpAndSettle();
      check(speech.saved).isEmpty();
      check(calls).deepEquals(["signOut"]);
    });

    testWidgets("slides its messages in and out", (t) async {
      erases = false;
      await page(t);
      final Finder tile = find.ancestor(
        of: row,
        matching: find.byType(SettingsRow),
      );
      final double height = t.getSize(tile).height;
      final double top = t.getTopLeft(tile).dy;
      await confirm(t);
      await t.pumpAndSettle();
      check(t.getSize(tile).height).equals(height);
      check(t.getTopLeft(tile).dy).equals(top);
      final Finder slide = find
          .ancestor(
            of: find.textContaining(stuck),
            matching: find.byType(ClipRect),
          )
          .first;
      final double full = t.getSize(slide).height;
      hold = Completer();
      await confirm(t);
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      await t.pump(const Duration(milliseconds: 60));
      check(t.getSize(tile).height).equals(height);
      check(t.getSize(slide).height)
        ..isGreaterThan(0)
        ..isLessThan(full);
      hold!.complete();
      await t.pumpAndSettle();
    });

    testWidgets("says so when it fails, and can be tried again", (t) async {
      erases = false;
      final OpenBubblesNetwork network = await page(t);
      await confirm(t);
      await t.pumpAndSettle();
      check(find.textContaining(stuck)).findsOne();
      check(find.byType(SnackBar)).findsNothing();
      check(network.connected).isFalse();
      check(network.error).isNull();
      erases = true;
      await confirm(t);
      await t.pumpAndSettle();
      check(calls).deepEquals(["signOut", "signOut"]);
      check(find.textContaining(stuck)).findsNothing();
      check(row).findsNothing();
    });

    testWidgets("waits while iMessage is at work or already signing out", (
      t,
    ) async {
      final OpenBubblesNetwork network = await page(t);
      VoidCallback? tap() => t
          .widget<SettingsRow>(
            find.ancestor(of: row, matching: find.byType(SettingsRow)),
          )
          .onTap;
      check(tap()).isNotNull();
      hold = Completer();
      final Future<bool> restore = network.request("restore");
      await t.pump();
      check(tap()).isNull();
      hold!.complete();
      hold = null;
      await restore;
      await t.pumpAndSettle();
      check(tap()).isNotNull();

      hold = Completer();
      calls.clear();
      await confirm(t);
      await t.pump();
      await t.pump(Durations.extralong4);
      check(tap()).isNull();
      // Nothing can be started under it, and a second call joins the first.
      check(await network.request("restore")).isFalse();
      final Future<void> again = network.signOut();
      hold!.complete();
      await again;
      await t.pumpAndSettle();
      check(calls).deepEquals(["signOut"]);
      check(row).findsNothing();
    });

    testWidgets("leaves setup ready to start without the engine again", (
      t,
    ) async {
      final OpenBubblesNetwork network = await page(t);
      await confirm(t);
      await t.pumpAndSettle();
      check(network.stage).equals("stopped");
      calls.clear();
      await t.tap(connect);
      await t.pumpAndSettle();
      check(calls).deepEquals(["restore"]);
      check(find.text("Mac registration key")).findsOne();
      check(pick).findsNothing();
    });
  });
}
