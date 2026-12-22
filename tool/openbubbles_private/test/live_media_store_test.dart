import "dart:typed_data";

import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as n;
import "package:loom_openbubbles_private/live_media_store.dart";

final _file = n.Attachment(
  aType: n.AttachmentType.inline(Uint8List(1)),
  part_: 0,
  iris: false,
  mime: "audio/x-caf",
  utiType: "com.apple.coreaudio-format",
  name: "voice.caf",
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalcat.loom/openbubbles");
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final source = "loom-imessage:${"a" * 32}";
  final saved = <String, Uint8List>{};
  String? scope;
  LiveMediaStore open() =>
      LiveMediaStore(scope: () => scope, describe: (_) async => "descriptor");

  setUp(() {
    saved.clear();
    scope = "1" * 32;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final key = "${args["scope"]}/${args["id"]}";
      switch (call.method) {
        case "mediaSave":
          saved[key] = args["bytes"] as Uint8List;
        case "mediaLoad":
          return saved[key];
        case "mediaForget":
          saved.remove(key);
        case "mediaClear":
          saved.removeWhere((k, _) => k.startsWith("${args["scope"]}/"));
        default:
          fail("unexpected ${call.method}");
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test("a new worker can load what the last one saved, in one login", () async {
    await open().save(source, _file);
    expect(await open().load(source), "descriptor");
    expect(await open().load("loom-imessage:${"b" * 32}"), isNull);
    expect(await open().load("https://example.test"), isNull);
    scope = "2" * 32;
    expect(await open().load(source), isNull);
    scope = null;
    expect(await open().load(source), isNull);
  });

  test("unsending or clearing right after a save leaves nothing", () async {
    final store = open();
    final save = store.save(source, _file);
    await store.forget(source);
    await save;
    expect(saved, isEmpty);
    final before = store.generation;
    final late = store.save(source, _file);
    await store.clear();
    await late;
    expect(saved, isEmpty);
    expect(store.generation, isNot(before));
  });

  test("a failed save is silent, a failed clear is not", () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: "history_unavailable"),
    );
    await open().save(source, _file);
    await expectLater(open().clear(), throwsA(isA<PlatformException>()));
  });
}
