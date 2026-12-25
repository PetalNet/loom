import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/voice_bar.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact, MediaThumbnail;
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";

/// Holds each media send until the test lets it through.
class _Sends extends MockLoom {
  final sent = <String>[];
  final waveforms = <List<double>?>[];
  final gate = Completer<void>();

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async {
    await gate.future;
    sent.add(filename);
    waveforms.add(waveform);
  }
}

/// #398 in the chat itself: the recorded note is the message bar, with no
/// row of its own above it, before and while it is sent.
@Dependencies([Composer])
void main() {
  testWidgets("a voice note is reviewed and sent from the message bar", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Sends();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(const AsyncData(IListConst([]))),
        ],
        child: MaterialApp(
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Size barSize = t.getSize(find.byType(VoiceBar));
    // Stop, then send, take the record button's place beside the field, and
    // stop is the only control while recording.
    final Rect button = t.getRect(find.byTooltip("Record voice"));
    chatContainer(t)
        .read(composerProvider.notifier)
        .show(const ComposerState(recording: true));
    await t.pump(const Duration(milliseconds: 400));
    check(t.getRect(find.byTooltip("Stop recording").hitTestable()))
        .equals(button);
    check(find.byTooltip("Record voice").evaluate()).isEmpty();
    check(find.byTooltip("Send voice note").evaluate()).isEmpty();
    // What stopping a recording leaves behind.
    chatContainer(t)
        .read(composerProvider.notifier)
        .show(
          ComposerState(
            voice: VoiceDraft(
              file: XFile.fromData(
                Uint8List.fromList([1, 2, 3]),
                path: "voice.m4a",
                name: "voice.m4a",
                mimeType: "audio/mp4",
              ),
              durationMs: 4000,
              bars: const [.3, 1, .6],
            ),
          ),
        );
    await t.pumpAndSettle();

    // The bar is the note, the same size, and nothing else was added.
    check(t.getSize(find.byType(VoiceBar))).equals(barSize);
    check(find.byTooltip("Play audio").hitTestable().evaluate()).isNotEmpty();
    check(find.text("0:04").evaluate()).isNotEmpty();
    check(find.byTooltip("Discard draft").evaluate()).isEmpty();
    check(find.byTooltip("Attachments").hitTestable().evaluate()).isEmpty();
    check(find.byTooltip("Stop recording").evaluate()).isEmpty();
    check(t.getRect(find.byTooltip("Send voice note").hitTestable()))
        .equals(button);

    await t.tap(find.byTooltip("Send voice note"));
    await t.pump();
    // A bridge without native voice notes asks first.
    final bool asAudio = find.text("Send audio").evaluate().isNotEmpty;
    if (asAudio) {
      await t.tap(find.text("Send audio"));
      await t.pumpAndSettle();
    }
    await t.pump();
    // While it goes there is no progress row, and it can't go twice.
    check(find.byType(LinearProgressIndicator).evaluate()).isEmpty();
    check(find.textContaining("Queueing attachment").evaluate()).isEmpty();
    check(t.getSize(find.byType(VoiceBar))).equals(barSize);
    await t.tap(find.byTooltip("Send voice note"), warnIfMissed: false);
    await t.tap(find.byTooltip("Discard voice note"), warnIfMissed: false);
    session.gate.complete();
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["voice.m4a"]);
    // A voice note goes out with the waveform its recorder drew; a plain
    // audio file sent in its place has none.
    check(session.waveforms.single).equals(asAudio ? null : const [.3, 1, .6]);
    // The field is back.
    check(find.byTooltip("Send voice note").evaluate()).isEmpty();
    check(find.byTooltip("Record voice").hitTestable().evaluate()).isNotEmpty();
  });
}
