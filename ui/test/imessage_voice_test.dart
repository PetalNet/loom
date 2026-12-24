import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/data/caf.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

const Direct _direct = (
  sender: "mailto:me@example.org",
  peer: "tel:+14155550123",
);

Wire _row(String text, [Wire? media]) => {
  "id": "note",
  "sender": _direct.peer,
  "recipient": _direct.sender,
  "mine": false,
  "time": 1000,
  "text": text,
  "status": "received",
  "media": ?media,
};

Wire _voice(String mime, {String? caption}) => {
  "source": "loom-imessage:${"a" * 32}",
  "filename": "Audio Message.caf",
  "mimetype": mime,
  "size": 12,
  "voice": true,
  "caption": ?caption,
};

/// A CAF file with [packets] of variable size at 24 kHz, 20 ms each.
Uint8List _caf(
  List<List<int>> packets, {
  String codec = "opus",
  bool open = false,
}) {
  final out = BytesBuilder()..add([...ascii.encode("caff"), 0, 1, 0, 0]);
  void chunk(String type, List<int> body, {bool open = false}) => out
    ..add(ascii.encode(type))
    ..add(
      open
          ? List.filled(8, 255)
          : (ByteData(8)..setUint32(4, body.length)).buffer.asUint8List(),
    )
    ..add(body);
  chunk("desc", [
    ...(ByteData(8)..setFloat64(0, 24000)).buffer.asUint8List(),
    ...ascii.encode(codec),
    ...(ByteData(20)
          ..setUint32(8, 480)
          ..setUint32(12, 1))
        .buffer
        .asUint8List(),
  ]);
  chunk("pakt", [
    ...(ByteData(24)
          ..setUint32(4, packets.length)
          ..setUint32(12, packets.length * 480 - 100)
          ..setUint32(16, 60))
        .buffer
        .asUint8List(),
    for (final p in packets) ...[
      if (p.length > 127) 0x80 | p.length >> 7,
      p.length & 127,
    ],
  ]);
  chunk("data", [0, 0, 0, 0, for (final p in packets) ...p], open: open);
  return out.takeBytes();
}

/// Each Ogg page's flags, time and packets.
List<({int flags, int time, List<List<int>> packets})> _pages(Uint8List ogg) {
  final result = <({int flags, int time, List<List<int>> packets})>[];
  final data = ByteData.sublistView(ogg);
  for (var at = 0; at < ogg.length;) {
    check(ascii.decode(ogg.sublist(at, at + 4))).equals("OggS");
    check(data.getUint32(at + 18, Endian.little)).equals(result.length);
    final int count = ogg[at + 26];
    int p = at + 27 + count;
    final packets = <List<int>>[];
    var packet = <int>[];
    for (final int n in ogg.sublist(at + 27, at + 27 + count)) {
      packet.addAll(ogg.sublist(p, p += n));
      if (n < 255) {
        packets.add(packet);
        packet = [];
      }
    }
    result.add((
      flags: ogg[at + 5],
      time: data.getUint32(at + 6, Endian.little),
      packets: packets,
    ));
    at = p;
  }
  return result;
}

void main() {
  test("a saved voice note is audio, whatever type its sender gave", () {
    for (final mime in [
      "audio/x-caf",
      "audio/amr",
      "application/octet-stream",
    ]) {
      final Event event = localEvents("me", "room", _direct, {
        "note": _row("Voice message", _voice(mime)),
      }).single;
      check(event.kind).equals("audio");
      check(event.media!.mimetype!).startsWith("audio/");
      check(event.body).equals("Voice message");
    }
  });

  test("the attachment placeholder never reaches a preview", () {
    check(localBody(_row("[Attachment]", _voice("audio/x-caf"))))
        .equals("Voice message");
    check(
      localBody(_row("[Attachment]hi", _voice("audio/x-caf", caption: "hi"))),
    ).equals("hi");
    // Rows saved before attachments were kept have nothing left to play.
    check(localBody(_row("[Attachment]"))).equals("Attachment unavailable");
    check(localBody(_row("hello"))).equals("hello");
  });

  test("a CAF voice note becomes Ogg with the same Opus packets", () {
    // 0x48 is one 20 ms frame.
    final List<List<int>> packets = [
      for (var i = 0; i < 300; i++) [0x48, ...List.filled(i, i & 255)],
    ];
    for (final open in [false, true]) {
      final List<({int flags, List<List<int>> packets, int time})> pages =
          _pages(oggFromCaf(_caf(packets, open: open)));
      final List<int> head = pages.first.packets.single;
      check(ascii.decode(head.sublist(0, 8))).equals("OpusHead");
      check(head[9]).equals(1);
      check(head[10]).equals(120); // 60 frames of priming, at 48 kHz.
      check(ascii.decode(pages[1].packets.single.sublist(0, 8)))
          .equals("OpusTags");
      check([for (final p in pages.skip(2)) ...p.packets]).deepEquals(packets);
      check(pages.first.flags).equals(2);
      check(pages.last.flags).equals(4);
      check(pages.last.time).equals(120 + (300 * 480 - 100) * 2);
    }
  });

  test("other audio and broken files are left alone", () {
    final Uint8List caf = _caf([
      [0x48, 1, 2],
    ]);
    for (final Uint8List bytes in [
      Uint8List(0),
      Uint8List.fromList(ascii.encode("#!AMR\n12345678")),
      _caf([
        [1, 2],
      ], codec: "aac "),
      for (var n = 1; n < caf.length; n++) Uint8List.sublistView(caf, 0, n),
    ]) {
      check(identical(oggFromCaf(bytes), bytes)).isTrue();
    }
  });
}
