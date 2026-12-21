import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/media/data/voice_source_io.dart";
import "package:loom_ui_shell/src/features/media/presentation/audio_player.dart";
import "package:material_ui/material_ui.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("permission denial leaves no active recording", () async {
    const channel = MethodChannel("com.llfbandit.record/messages");
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return call.method == "hasPermission" ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final recorder = VoiceRecorder();
    check(await recorder.start()).isFalse();
    await recorder.cancel();
    await recorder.dispose();
    check(methods.contains("start")).isFalse();
    check(methods.last).equals("dispose");
  });

  test("a native voice draft survives temporary file cleanup", () async {
    final dir = await Directory.systemTemp.createTemp("voice-test");
    addTearDown(() => dir.delete(recursive: true));
    final file = File("${dir.path}/note.m4a");
    await file.writeAsBytes([1, 2, 3]);
    final draft = VoiceDraft(
      file: await voiceFile(file.path),
      durationMs: 1000,
    );
    await releaseVoice(file.path, file.path);
    check(file.existsSync()).isFalse();
    check(draft.file.name).equals("voice.m4a");
    check(draft.file.mimeType).equals("audio/mp4");
    check(await draft.file.readAsBytes()).deepEquals([1, 2, 3]);
  });

  testWidgets("audio loads on demand, retries and keeps download available", (
    t,
  ) async {
    var loads = 0;
    var downloads = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioPlayerTile(
            mime: "audio/mp4",
            durationMs: 61000,
            onDownload: () => downloads++,
            load: () async {
              loads++;
              throw StateError("private error");
            },
          ),
        ),
      ),
    );
    check(loads).equals(0);
    check(find.text("1:01").evaluate().length).equals(1);
    await t.tap(find.byTooltip("Play audio"));
    await t.pumpAndSettle();
    check(loads).equals(1);
    check(find.text("Can't play audio").evaluate().length).equals(1);
    await t.tap(find.byTooltip("Retry audio"));
    await t.pumpAndSettle();
    check(loads).equals(2);
    await t.tap(find.byTooltip("Save audio"));
    check(downloads).equals(1);
  });
}
