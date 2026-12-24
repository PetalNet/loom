import "dart:convert";
import "dart:math" as math;
import "dart:typed_data";

/// iPhone voice notes are Opus in Apple's CAF container, which Android's
/// player can't open. Moves the same Opus packets into an Ogg file, without
/// decoding them. Anything else is returned as it came.
Uint8List oggFromCaf(Uint8List bytes) {
  try {
    return _remux(bytes) ?? bytes;
  } on Object {
    // Truncated or malformed: let the player report it.
    return bytes;
  }
}

Uint8List? _remux(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  String tag(int at) => latin1.decode(Uint8List.sublistView(bytes, at, at + 4));
  if (bytes.length < 8 || tag(0) != "caff") return null;

  double? rate;
  var packetSize = 0;
  var channels = 0;
  int? validFrames;
  var priming = 0;
  var sizes = const <int>[];
  Uint8List? audio;
  for (var at = 8; at + 12 <= bytes.length;) {
    final String type = tag(at);
    final int start = at + 12;
    // Sizes are 64-bit; -1 means that the audio runs to the end of the file.
    final int high = data.getUint32(at + 4);
    final int low = data.getUint32(at + 8);
    final bool open = high == 0xffffffff && low == 0xffffffff;
    if (!open && high != 0) return null;
    final int end = open ? bytes.length : start + low;
    if (end > bytes.length) return null;
    switch (type) {
      case "desc":
        rate = data.getFloat64(start);
        if (tag(start + 8) != "opus") return null;
        packetSize = data.getUint32(start + 16);
        channels = data.getUint32(start + 24);
      case "pakt":
        final int count = data.getUint32(start + 4);
        validFrames = data.getUint32(start + 12);
        priming = data.getUint32(start + 16);
        if (packetSize == 0) {
          if (count > end - start) return null;
          int p = start + 24;
          sizes = List.generate(count, (_) {
            var n = 0;
            int byte;
            do {
              byte = bytes[p++];
              n = n << 7 | byte & 0x7f;
            } while (byte & 0x80 != 0);
            return n;
          });
        }
      case "data":
        // Skips the edit count.
        audio = Uint8List.sublistView(bytes, start + 4, end);
    }
    at = end;
  }
  if (audio == null || rate == null || rate <= 0) return null;
  if (channels < 1 || channels > 2) return null;
  if (packetSize > 0) {
    sizes = List.filled(audio.length ~/ packetSize, packetSize);
  }
  if (sizes.isEmpty) return null;

  // Ogg Opus always counts time at 48 kHz.
  int at48k(int frames) => (frames * 48000 / rate!).round();
  final int skip = math.min(at48k(priming), 0xffff);
  final head = ByteData(19)
    ..setUint8(8, 1)
    ..setUint8(9, channels)
    ..setUint16(10, skip, Endian.little)
    ..setUint32(12, rate.round(), Endian.little);
  final Uint8List headBytes = head.buffer.asUint8List()
    ..setAll(0, ascii.encode("OpusHead"));
  final tags = Uint8List(20)
    ..setAll(0, ascii.encode("OpusTags"))
    ..[8] = 4
    ..setAll(12, ascii.encode("Loom"));

  final out = BytesBuilder(copy: false);
  var page = 0;
  void write(List<Uint8List> packets, int granule, {bool last = false}) =>
      out.add(_page(packets, granule, page++, last: last));
  write([headBytes], 0);
  write([tags], 0);

  var offset = 0;
  var time = 0;
  var written = 0;
  var segments = 0;
  var pending = <Uint8List>[];
  final int? total = validFrames == null || validFrames == 0
      ? null
      : skip + at48k(validFrames);
  for (final (i, size) in sizes.indexed) {
    final packet = Uint8List.sublistView(audio, offset, offset + size);
    offset += size;
    final int? samples = _samples(packet);
    final int lacing = size ~/ 255 + 1;
    if (samples == null || lacing > 255) return null;
    if (segments + lacing > 255) {
      write(pending, written = time);
      pending = [];
      segments = 0;
    }
    pending.add(packet);
    segments += lacing;
    time += samples;
    if (i == sizes.length - 1) {
      // Ending early trims the encoder's padding.
      final int ends = total == null ? time : math.min(total, time);
      write(pending, math.max(written, ends), last: true);
    }
  }
  return out.takeBytes();
}

/// Samples at 48 kHz in an Opus packet, from its first bytes (RFC 6716, 3.1).
int? _samples(Uint8List packet) {
  if (packet.isEmpty) return null;
  final int config = packet[0] >> 3;
  final int frame = switch (config) {
    < 12 => const [480, 960, 1920, 2880][config & 3],
    < 16 => const [480, 960][config & 1],
    _ => const [120, 240, 480, 960][config & 3],
  };
  final int frames = switch (packet[0] & 3) {
    0 => 1,
    1 || 2 => 2,
    _ => packet.length < 2 ? 0 : packet[1] & 0x3f,
  };
  return frames == 0 ? null : frame * frames;
}

Uint8List _page(
  List<Uint8List> packets,
  int granule,
  int number, {
  required bool last,
}) {
  final List<int> lacing = [
    for (final p in packets) ...[
      ...List.filled(p.length ~/ 255, 255),
      p.length % 255,
    ],
  ];
  final page = BytesBuilder()
    ..add(ascii.encode("OggS"))
    ..add([0, (number == 0 ? 2 : 0) | (last ? 4 : 0)])
    ..add(
      (ByteData(20)
            ..setUint32(0, granule & 0xffffffff, Endian.little)
            ..setUint32(4, granule ~/ 0x100000000, Endian.little)
            ..setUint32(8, 1, Endian.little)
            ..setUint32(12, number, Endian.little))
          .buffer
          .asUint8List(),
    )
    ..add([lacing.length, ...lacing]);
  packets.forEach(page.add);
  final Uint8List bytes = page.takeBytes();
  var crc = 0;
  for (final byte in bytes) {
    crc ^= byte << 24;
    for (var i = 0; i < 8; i++) {
      crc =
          (crc & 0x80000000 != 0 ? (crc << 1) ^ 0x04c11db7 : crc << 1) &
          0xffffffff;
    }
  }
  ByteData.sublistView(bytes).setUint32(22, crc, Endian.little);
  return bytes;
}
