import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/staged_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";

class _Large extends XFile {
  new() : super("large.bin");
  @override
  Future<int> length() async => draftByteLimit + 1;

  @override
  Future<Uint8List> readAsBytes() => throw ArgumentError("Should not read");
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/media_drafts");
  final storage = <String, Uint8List>{};
  const user = "@lena:test";
  const room = "!test:example";
  final DraftItem image = (
    id: "a",
    name: "🌿.png",
    mime: "image/png",
    bytes: Uint8List.fromList([0, 255]),
    caption: "garden",
    voiceMs: null,
    voiceBars: null,
  );
  final DraftItem voice = (
    id: "x",
    name: "audio.ogg",
    mime: "audio/ogg",
    bytes: Uint8List.fromList([1, 2, 3]),
    caption: "",
    voiceMs: 1200,
    voiceBars: Uint8List.fromList([64, 255, 128]),
  );
  var fail = false;

  /// How many reads are still to fail, and what was moved out of the way.
  var failing = 0;
  final aside = <String, Uint8List>{};
  setUp(() {
    MediaDrafts.reset();
    storage.clear();
    fail = false;
    failing = 0;
    aside.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == "load") {
            if (failing-- > 0) {
              throw PlatformException(code: "draft_unavailable");
            }
            return storage[call.arguments];
          }
          if (fail) throw PlatformException(code: "write_failed");
          final args = call.arguments as List<Object?>;
          final key = args.first! as String;
          final bytes = args.last as Uint8List?;
          if (call.method == "replace") aside[key] = storage[key]!;
          if (bytes == null) {
            storage.remove(key);
          } else {
            storage[key] = bytes;
          }
          return null;
        });
  });
  test("files of a chat on this device alone go with its network", () async {
    final String local = localRoomId((
      sender: "mailto:me@example.org",
      peer: "tel:+14155550123",
    ), "a" * 32);
    await MediaDrafts.save(user, local, [image]);
    await MediaDrafts.save(user, room, [image]);
    await check(MediaDrafts.eraseApple(() => throw StateError("not erased")))
        .throws<StateError>();
    await MediaDrafts.save(user, local, [voice]);
    check((await MediaDrafts.load(user, local)).single.voiceMs).equals(1200);
    await MediaDrafts.eraseApple(() async => storage.clear());
    // What an open chat saves after that is not written back.
    await MediaDrafts.save(user, local, [image]);
    await MediaDrafts.save(user, room, [image]);
    check(await MediaDrafts.load(user, local)).isEmpty();
    check(await MediaDrafts.load(user, room)).length.equals(1);
    MediaDrafts.keepApple();
    await MediaDrafts.save(user, local, [image]);
    check(await MediaDrafts.load(user, local)).length.equals(1);
  });
  test(
    "binary media and captions survive reload, scoped to user and room",
    () async {
      await MediaDrafts.save(user, room, [image, voice]);
      final List<DraftItem> items = await MediaDrafts.load(user, room);
      check(items).length.equals(2);
      check(items.first.bytes).deepEquals([0, 255]);
      check(items.first.caption).equals("garden");
      check(items.first.name).equals("🌿.png");
      check(items.first.mime).equals("image/png");
      check(items.last.voiceMs).equals(1200);
      check(items.last.voiceBars).isNotNull().deepEquals([64, 255, 128]);
      check(items.first.voiceBars).isNull();
      check(items.last.bytes).deepEquals([1, 2, 3]);
      check(await MediaDrafts.load("other", room)).isEmpty();
      check(await MediaDrafts.load(user, "other")).isEmpty();
    },
  );
  test("ordered replace and clear leave other drafts alone", () async {
    await Future.wait([
      MediaDrafts.save(user, room, [voice]),
      MediaDrafts.save(user, "other", [image]),
      MediaDrafts.save(user, room, []),
    ]);
    check(await MediaDrafts.load(user, room)).isEmpty();
    check((await MediaDrafts.load(user, "other")).single.caption)
        .equals("garden");
  });
  test(
    "failed replacement preserves previous draft and does not poison clear",
    () async {
      await MediaDrafts.save(user, room, [voice]);
      fail = true;
      await check(MediaDrafts.save(user, room, [image]))
          .throws<PlatformException>();
      check((await MediaDrafts.load(user, room)).single.voiceMs).equals(1200);
      fail = false;
      await MediaDrafts.save(user, room, []);
      check(storage).isEmpty();
    },
  );
  test("reject unreadable drafts instead of treating them as sent", () async {
    await MediaDrafts.save(user, room, [voice]);
    storage[storage.keys.single] = Uint8List.fromList([0]);
    await check(MediaDrafts.load(user, room)).throws<FormatException>();
  });

  test("only a damaged draft gives way", () async {
    await MediaDrafts.save(user, room, [voice]);
    final String key = storage.keys.single;
    failing = 3;
    for (var i = 0; i < 2; i++) {
      await check(MediaDrafts.load(user, room)).throws<PlatformException>();
    }
    await check(StagedDrafts.add(user, room, [])).throws<PlatformException>();
    check(aside).isEmpty();
    check((await MediaDrafts.load(user, room)).single.voiceMs).equals(1200);

    storage[key] = Uint8List.fromList([0]);
    await check(MediaDrafts.load(user, room)).throws<DamagedDraft>();
    // An empty bar has nothing to put in its place.
    await MediaDrafts.save(user, room, []);
    check(storage[key]).isNotNull().deepEquals([0]);
    fail = true;
    await check(MediaDrafts.save(user, room, [image]))
        .throws<PlatformException>();
    check(storage[key]).isNotNull().deepEquals([0]);
    fail = false;
    await MediaDrafts.save(user, room, [image]);
    check(aside[key]).isNotNull().deepEquals([0]);
    await MediaDrafts.save(user, room, []);
    check(storage).isEmpty();
  });

  test("a file joins a draft that can never be read by replacing it", () async {
    await MediaDrafts.save(user, room, [voice]);
    final String key = storage.keys.single;
    storage[key] = Uint8List.fromList([0]);
    await StagedDrafts.add(user, room, [
      newPick(XFile.fromData(image.bytes, path: "b.png"), caption: "garden"),
    ]);
    check((await StagedDrafts.load(user, room)).items.single.caption)
        .equals("garden");
    check(aside[key]).isNotNull().deepEquals([0]);
  });

  test("a voice draft saved before waveforms were kept still opens", () async {
    await MediaDrafts.save(user, room, [voice]);
    final ByteData data = const StandardMessageCodec().encodeMessage([
      1,
      [
        ["audio.ogg", "audio/ogg", voice.bytes, "", 1200],
      ],
    ])!;
    storage[storage.keys.single] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final DraftItem old = (await MediaDrafts.load(user, room)).single;
    check(old.voiceMs).equals(1200);
    check(old.voiceBars).isNull();
  });

  test(
    "staged file reads precede immediate restore and preserve missing MIME",
    () async {
      final List<DraftPick> picks = [
        (
          id: "one",
          file: XFile.fromData(image.bytes, path: "one.png", name: "one.png"),
          caption: "Original",
        ),
      ];
      final Future<void> write = StagedDrafts.save(user, room, picks);
      picks.clear();
      final Future<StagedMedia> restore = StagedDrafts.load(user, room);
      await write;
      final StagedMedia draft = await restore;
      check(draft.voices).isEmpty();
      final DraftPick item = draft.items.single;
      check(item.file.name).equals("one.png");
      check(item.file.mimeType).isNull();
      check(await item.file.readAsBytes()).deepEquals(image.bytes);
      check(item.caption).equals("Original");
    },
  );

  test("files saved before they had an ID get one for good", () async {
    await MediaDrafts.save(user, room, [image, image]);
    final [Object? version, Object? items] =
        const StandardMessageCodec().decodeMessage(
              ByteData.sublistView(storage.values.single),
            )!
            as List<Object?>;
    final ByteData data = const StandardMessageCodec().encodeMessage([
      version,
      [
        for (final item in items! as List<Object?>)
          (item! as List<Object?>).take(6).toList(),
      ],
    ])!;
    storage[storage.keys.single] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final Uint8List old = storage.values.single;
    Future<List<String>> ids([String of = room]) async => [
      for (final item in (await StagedDrafts.load(user, of)).items) item.id,
    ];
    // They open while nothing can be saved, with the same IDs each time.
    fail = true;
    final List<String> first = await ids();
    check(first.toSet()).length.equals(2);
    check(await ids()).deepEquals(first);
    fail = false;
    // Every reader has those IDs, so one can be taken out, and the other
    // keeps its own.
    await StagedDrafts.remove(user, room, first.first);
    check(await ids()).deepEquals([first.last]);
    await StagedDrafts.add(user, room, [
      newPick(XFile.fromData(image.bytes, path: "b.png")),
    ]);
    check((await ids()).first).equals(first.last);
    // The bars go by ID in every room, so no other room has the same.
    await MediaDrafts.save(user, "!other:example", [image, image]);
    storage[storage.keys.last] = old;
    check(first.toSet().intersection((await ids("!other:example")).toSet()))
        .isEmpty();
  });

  test("a file is added once and removed alone, by its ID", () async {
    XFile file() =>
        XFile.fromData(image.bytes, path: "image.png", name: "image.png");
    final DraftPick one = newPick(file());
    final DraftPick two = newPick(file());
    for (final picks in [
      [one],
      [one, two],
      [two],
    ]) {
      await StagedDrafts.add(user, room, picks);
    }
    Future<List<String>> ids() async => [
      for (final item in (await StagedDrafts.load(user, room)).items) item.id,
    ];
    check(await ids()).deepEquals([one.id, two.id]);
    await StagedDrafts.remove(user, room, one.id);
    check(await ids()).deepEquals([two.id]);
    await StagedDrafts.remove(user, room, two.id);
    check(storage).isEmpty();
  });

  test("each recording keeps its own duration, beside anything", () async {
    DraftPick pick(String id) => (
      id: id,
      file: XFile.fromData(
        voice.bytes,
        path: voice.name,
        name: voice.name,
        mimeType: voice.mime,
      ),
      caption: "",
    );
    const DraftVoice note = (ms: 1200, bars: [0.6, 1, 0.2]);
    await StagedDrafts.save(user, room, [pick("voice")], {"voice": note});
    final StagedMedia saved = await StagedDrafts.load(user, room);
    check(saved.voices.keys).deepEquals(["voice"]);
    check(saved.voices["voice"]!.ms).equals(1200);
    // The waveform the recorder drew comes back with the note.
    check(saved.voices["voice"]!.bars).isNotNull().deepEquals([0.6, 1, 0.2]);
    check(saved.items.single.file.mimeType).equals("audio/ogg");
    final DraftPick photo = (
      id: "photo",
      file: XFile.fromData(image.bytes, mimeType: image.mime),
      caption: "",
    );
    // Only a recording has any.
    await StagedDrafts.save(user, room, [photo], {"photo": note});
    check((await StagedDrafts.load(user, room)).voices).isEmpty();
    await StagedDrafts.save(
      user,
      room,
      [pick("voice"), photo],
      {"voice": note},
    );
    await StagedDrafts.add(
      user,
      room,
      [pick("late"), pick("song")],
      {"late": (ms: 900, bars: null)},
    );
    final Map<String, DraftVoice> all = (await StagedDrafts.load(
      user,
      room,
    )).voices;
    check({for (final e in all.entries) e.key: e.value.ms})
        .deepEquals({"voice": 1200, "late": 900});
    check(all["late"]!.bars).isNull();
    await StagedDrafts.remove(user, room, "photo");
    check((await StagedDrafts.load(user, room)).voices).length.equals(2);
    await StagedDrafts.save(user, room, []);
    check(storage).isEmpty();
  });

  test("oversized staged files are rejected before reading any data", () async {
    final Future<void> tooLarge = StagedDrafts.save(user, room, [
      newPick(_Large()),
    ]);
    await check(tooLarge).throws<StateError>();
    check(storage).isEmpty();
  });
}
