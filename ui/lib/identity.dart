import "dart:convert";
import "dart:ui" as ui;

import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";

import "control.dart";
import "providers.dart";
import "style.dart";

const _symbols = <IconData>[
  Symbols.work_rounded,
  Symbols.home_rounded,
  Symbols.favorite_rounded,
  Symbols.star_rounded,
  Symbols.sports_esports_rounded,
  Symbols.school_rounded,
  Symbols.music_note_rounded,
  Symbols.pets_rounded,
];
const _colors = [
  Color(0xff6143a0),
  Color(0xff006c58),
  Color(0xffad325a),
  Color(0xff2759a8),
  Color(0xff894710),
];

class AccountMark extends ConsumerWidget {
  const new({
    required this.session,
    required this.network,
    required this.scope,
    this.size = 24,
    super.key,
  });
  final LoomSession session;
  final Network network;
  final String scope;
  final double size;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final data = ref
        .watch(controlProvider(session))
        .value("iconData", "", scope: scope);
    return customMark(data, network, size);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(EnumProperty<Network>("network", network))
      ..add(StringProperty("scope", scope))
      ..add(DoubleProperty("size", size));
  }
}

Widget customMark(String data, Network network, double size) {
  final fallback = Mark(network, size: size);
  Widget? art;
  if (data.startsWith("emoji:")) {
    art = FittedBox(
      child: Text(
        data.substring(6),
        style: const TextStyle(fontFamily: emojiFamily),
      ),
    );
  } else if (data.startsWith("symbol:")) {
    final bits = data.split(":");
    if (bits.length == 3) {
      final icon = _symbols
          .where((i) => i.codePoint == int.tryParse(bits[1]))
          .firstOrNull;
      if (icon != null) {
        art = ColoredBox(
          color: Color(int.tryParse(bits[2]) ?? 0xff6143a0),
          child: Icon(icon, color: Colors.white, size: size * .7),
        );
      }
    }
  } else if (data.startsWith("image:")) {
    try {
      art = Image.memory(
        base64Decode(data.substring(6)),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      );
    } on FormatException {
      return fallback;
    }
  }
  if (art == null) return fallback;
  return ClipRRect(
    borderRadius: BorderRadius.circular(size * .29),
    child: SizedBox.square(dimension: size, child: art),
  );
}

Control? currentControls(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  if (!container.read(accountProvider.exists)) return null;
  final session = container.read(accountProvider).value;
  return session == null ? null : container.read(controlProvider(session));
}

String routeName(BuildContext context, Endpoint r) =>
    currentControls(context)?.label(r.roomId, r.network.label) ??
    r.network.label;
Widget routeMark(BuildContext context, Endpoint r, double size) =>
    customMark(currentControls(context)?.icon(r.roomId) ?? "", r.network, size);

Future<String?> _picture(BuildContext c) async {
  final input = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1200,
    maxHeight: 1200,
  );
  if (input == null || !c.mounted) return null;
  if (await input.length() > 12 * 1024 * 1024) throw const FormatException();
  final codec = await ui.instantiateImageCodec(await input.readAsBytes());
  final frame = await codec.getNextFrame();
  codec.dispose();
  final image = frame.image;
  try {
    if (!c.mounted) return null;
    final offset = ValueNotifier<double>(.5);
    try {
      final ok = await showDialog<bool>(
        context: c,
        builder: (ctx) => AlertDialog(
          title: const Text("Crop account icon"),
          content: ValueListenableBuilder(
            valueListenable: offset,
            builder: (_, t, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 168,
                  child: RawImage(
                    image: image,
                    fit: BoxFit.cover,
                    alignment: Alignment(t * 2 - 1, t * 2 - 1),
                  ),
                ),
                if (image.width != image.height)
                  Slider(value: t, onChanged: (v) => offset.value = v),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("Use crop"),
            ),
          ],
        ),
      );
      if (ok != true) return null;
      final side = (image.width < image.height ? image.width : image.height)
          .toDouble();
      final rect = Rect.fromLTWH(
        (image.width - side) * offset.value,
        (image.height - side) * offset.value,
        side,
        side,
      );
      final record = ui.PictureRecorder();
      Canvas(record).drawImageRect(
        image,
        rect,
        const Rect.fromLTWH(0, 0, 144, 144),
        Paint()..filterQuality = FilterQuality.high,
      );
      final picture = record.endRecording();
      final crop = await picture.toImage(144, 144);
      picture.dispose();
      final bytes = await crop.toByteData(format: ui.ImageByteFormat.png);
      crop.dispose();
      return "image:${base64Encode(bytes!.buffer.asUint8List())}";
    } finally {
      offset.dispose();
    }
  } finally {
    image.dispose();
  }
}

Future<void> editIdentity(
  BuildContext c,
  Control prefs,
  String scope,
  Network network,
) async {
  var name = prefs.value("name", "", scope: scope);
  var icon = prefs.value("iconData", "", scope: scope);
  var color = _colors.first;
  var revision = 0;
  await showModalBottomSheet<void>(
    context: c,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        void symbol(IconData i) =>
            icon = "symbol:${i.codePoint}:${color.toARGB32()}";
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            22,
            0,
            22,
            MediaQuery.viewInsetsOf(ctx).bottom + 32,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Account identity",
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const Text("Only on this device"),
              const SizedBox(height: 16),
              Row(
                children: [
                  customMark(icon, network, 52),
                  const SizedBox(width: 12),
                  customMark(icon, network, 18),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      name.isEmpty ? network.label : name,
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: ValueKey(revision),
                initialValue: name,
                maxLength: 40,
                decoration: InputDecoration(
                  labelText: "Display name",
                  hintText: network.label,
                ),
                onChanged: (v) => update(() => name = v.trim()),
              ),
              Wrap(
                children: [
                  for (final i in _symbols)
                    IconButton(
                      tooltip: "Choose symbol",
                      icon: Icon(i, color: color),
                      onPressed: () => update(() => symbol(i)),
                    ),
                ],
              ),
              Wrap(
                children: [
                  for (final shade in _colors)
                    IconButton(
                      tooltip: "Choose color",
                      icon: Icon(
                        shade == color ? Symbols.check_circle : Symbols.circle,
                        color: shade,
                      ),
                      onPressed: () => update(() {
                        color = shade;
                        symbol(
                          _symbols
                                  .where(
                                    (i) => icon.startsWith(
                                      "symbol:${i.codePoint}:",
                                    ),
                                  )
                                  .firstOrNull ??
                              _symbols.first,
                        );
                      }),
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      maxLength: 1,
                      inputFormatters: [LengthLimitingTextInputFormatter(1)],
                      decoration: const InputDecoration(labelText: "Emoji"),
                      onChanged: (v) {
                        if (v.trim().isNotEmpty) {
                          update(() => icon = "emoji:$v");
                        }
                      },
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Symbols.photo),
                    label: const Text("Local image"),
                    onPressed: () async {
                      try {
                        final result = await _picture(ctx);
                        if (result != null && ctx.mounted) {
                          update(() => icon = result);
                        }
                      } on Object {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text(
                                "Couldn’t open that image. Try a smaller photo.",
                              ),
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
              Wrap(
                children: [
                  TextButton(
                    onPressed: () => update(() {
                      name = "";
                      revision++;
                    }),
                    child: const Text("Reset name"),
                  ),
                  TextButton(
                    onPressed: () => update(() => icon = ""),
                    child: const Text("Reset icon"),
                  ),
                  TextButton(
                    onPressed: () => update(() {
                      name = "";
                      icon = "";
                      revision++;
                    }),
                    child: const Text("Reset both"),
                  ),
                ],
              ),
              FilledButton(
                onPressed: () async {
                  await prefs.set(
                    "name",
                    name.isEmpty ? null : name,
                    scope: scope,
                  );
                  await prefs.set(
                    "iconData",
                    icon.isEmpty ? null : icon,
                    scope: scope,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text("Save changes"),
              ),
            ],
          ),
        );
      },
    ),
  );
}
