import "dart:convert";
import "dart:ui" as ui;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DoubleProperty,
        EnumProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/session/application/account.dart";
import "../features/session/domain/session.dart";
import "../features/settings/application/control.dart";
import "loom_dialog.dart";
import "network_mark.dart";
import "photo.dart";
import "rounded_menu_item.dart";
import "small_image.dart";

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
    required this.network,
    required this.scope,
    this.size = 24,
    super.key,
  });
  final Network network;
  final String scope;
  final double size;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String data, bool beeper) = ref.watch(
      controlProvider(session)
          .select((c) => (c.scopeMark(scope), c.scopeBeeperHosted(scope))),
    );
    return HostedMark(
      customMark(data, network, size),
      size: size,
      beeper: beeper,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<Network>("network", network))
      ..add(StringProperty("scope", scope))
      ..add(DoubleProperty("size", size));
  }
}

Widget customMark(String data, Network network, double size) {
  final fallback = Mark(network, size: size);
  if (data.startsWith(appMark)) {
    final MatrixApp? app = MatrixApp.values
        .asNameMap()[data.substring(appMark.length)];
    return app == null ? fallback : Mark(network, size: size, app: app);
  }
  Widget? art;
  if (data.startsWith("emoji:")) {
    art = FittedBox(
      child: Text(
        data.substring(6),
        style: const TextStyle(fontFamily: emojiFamily),
      ),
    );
  } else if (data.startsWith("symbol:")) {
    final List<String> bits = data.split(":");
    if (bits.length == 3) {
      final IconData? icon = _symbols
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
    // Preserve MemoryImage identity across inbox rebuilds. Dispose this
    // per-widget cache with its account instead of retaining icons globally.
    art = HookBuilder(
      builder: (c) {
        final Uint8List? bytes = useMemoized(() {
          try {
            return base64Decode(data.substring(6));
          } on FormatException {
            return null;
          }
        }, [data]);
        if (bytes == null) return fallback;
        return Image(
          image: SmallImage(
            bytes,
            side: (size * MediaQuery.devicePixelRatioOf(c)).ceil(),
          ),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        );
      },
    );
  } else if (data.startsWith(mediaMark)) {
    art = Consumer(
      builder: (_, ref, _) => switch (ref.watch(accountProvider).value) {
        null => fallback,
        _ => MatrixPhoto(
          source: data.substring(mediaMark.length),
          size: size,
          fallback: fallback,
        ),
      },
    );
  }
  if (art == null) return fallback;
  return ClipRRect(
    borderRadius: BorderRadius.circular(markRadius(size)),
    child: SizedBox.square(dimension: size, child: art),
  );
}

Control? currentControls(BuildContext context) {
  final ProviderContainer container = ProviderScope.containerOf(
    context,
    listen: false,
  );
  if (!container.read(accountProvider.exists)) return null;
  final LoomSession? session = container.read(accountProvider).value;
  return session == null ? null : container.read(controlProvider(session));
}

String routeName(BuildContext context, Endpoint r) =>
    currentControls(context)?.label(r.roomId, r.network.label) ??
    r.network.label;
Widget routeMark(BuildContext context, Endpoint r, double size) =>
    roomMark(currentControls(context), r.roomId, r.network, size);

/// A room's network mark: the icon chosen for its account or its bridge's
/// own ([Control.mark]), with Beeper's mark on it when Beeper hosts its
/// bridge and another bridge reaches the same network.
Widget roomMark(Control? controls, String room, Network network, double size) =>
    HostedMark(
      customMark(controls?.mark(room) ?? "", network, size),
      size: size,
      beeper: controls?.beeperHosted(room) ?? false,
    );

Future<String?> _picture(BuildContext c) async {
  final XFile? input = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1200,
    maxHeight: 1200,
  );
  if (input == null || !c.mounted) return null;
  if (await input.length() > 12 * 1024 * 1024) throw const FormatException();
  final Uint8List bytes = await input.readAsBytes();
  await checkPicture(bytes);
  final ui.Codec codec = await ui.instantiateImageCodec(bytes);
  final ui.FrameInfo frame = await codec.getNextFrame();
  codec.dispose();
  final ui.Image image = frame.image;
  try {
    if (!c.mounted) return null;
    final offset = ValueNotifier<double>(.5);
    try {
      final bool? ok = await showDialog<bool>(
        context: c,
        // It holds the picture to crop.
        // ignore: loom_lints/shared_confirm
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
      final double side =
          (image.width < image.height ? image.width : image.height).toDouble();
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
      final ui.Picture picture = record.endRecording();
      final ui.Image crop = await picture.toImage(144, 144);
      picture.dispose();
      final ByteData? bytes = await crop.toByteData(
        format: ui.ImageByteFormat.png,
      );
      crop.dispose();
      return "image:${base64Encode(bytes!.buffer.asUint8List())}";
    } finally {
      offset.dispose();
    }
  } finally {
    image.dispose();
  }
}

enum _Kind {
  original("Default", Symbols.restore_rounded),
  symbol("Symbol", Symbols.category_rounded),
  emoji("Emoji", Symbols.mood_rounded),
  image("Image", Symbols.image_rounded);

  new(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _symbolNames = [
  "Work",
  "Home",
  "Heart",
  "Star",
  "Games",
  "School",
  "Music",
  "Pets",
];
const _colorNames = ["Purple", "Teal", "Rose", "Blue", "Amber"];

Future<void> editIdentity(
  BuildContext c,
  Control prefs,
  String scope,
  Network network, {
  String title = "Account identity",
  String? unnamedAs,
  Widget Function(double size)? original,
}) async {
  String name = prefs.value("name", "", scope: scope);
  final String unnamed = unnamedAs ?? prefs.scopeNetworkLabel(scope, network);
  final String saved = prefs.value("iconData", "", scope: scope);
  _Kind kind =
      _Kind.values.asNameMap()[saved.split(":").first] ?? _Kind.original;
  final List<String> parts = saved.split(":");
  IconData symbol = _symbols.first;
  ui.Color color = _colors.first;
  var emoji = "";
  var photo = "";
  if (kind == _Kind.symbol && parts.length == 3) {
    symbol =
        _symbols
            .where((i) => i.codePoint == int.tryParse(parts[1]))
            .firstOrNull ??
        symbol;
    color =
        _colors
            .where((s) => s.toARGB32() == int.tryParse(parts[2]))
            .firstOrNull ??
        color;
  } else if (kind == _Kind.emoji && saved.startsWith("emoji:")) {
    emoji = saved.substring(6);
  } else if (kind == _Kind.image && saved.startsWith("image:")) {
    photo = saved;
  }
  var revision = 0;
  var saving = false;
  String? error;
  await showLoomDialog<void>(
    context: c,
    constraints: const BoxConstraints(maxWidth: 540),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final ColorScheme scheme = Theme.of(ctx).colorScheme;
        final TextTheme text = Theme.of(ctx).textTheme;
        final String icon = switch (kind) {
          _Kind.original => "",
          _Kind.symbol => "symbol:${symbol.codePoint}:${color.toARGB32()}",
          _Kind.emoji => emoji.isEmpty ? "" : "emoji:$emoji",
          _Kind.image => photo,
        };
        final bool valid = kind == _Kind.original || icon.isNotEmpty;
        void choose(_Kind next) {
          FocusScope.of(ctx).unfocus();
          update(() {
            kind = next;
            error = null;
          });
        }

        Future<void> pick() async {
          try {
            final String? result = await _picture(ctx);
            if (result != null && ctx.mounted) {
              update(() {
                photo = result;
                error = null;
              });
            }
          } on Object {
            if (ctx.mounted) {
              update(
                () => error = "Couldn’t open that image. Try a smaller photo.",
              );
            }
          }
        }

        Future<void> save() async {
          update(() {
            saving = true;
            error = null;
          });
          try {
            await prefs.set("name", name.isEmpty ? null : name, scope: scope);
            await prefs.set(
              "iconData",
              icon.isEmpty ? null : icon,
              scope: scope,
            );
            if (ctx.mounted) Navigator.pop(ctx);
          } on Object {
            if (ctx.mounted) {
              update(() {
                saving = false;
                error = "Couldn’t save changes. Try again.";
              });
            }
          }
        }

        Widget label(String title) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            title,
            style: text.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
          ),
        );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 20,
            ),
            child: AbsorbPointer(
              absorbing: saving,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(title, style: text.titleLarge)),
                      PopupMenuButton<String>(
                        tooltip: "Reset identity",
                        icon: const Icon(Symbols.more_vert_rounded),
                        itemBuilder: (_) => const [
                          RoundedMenuItem(
                            value: "name",
                            first: true,
                            child: Text("Reset name"),
                          ),
                          RoundedMenuItem(
                            value: "icon",
                            child: Text("Reset icon"),
                          ),
                          RoundedMenuItem(
                            value: "both",
                            last: true,
                            child: Text("Reset both"),
                          ),
                        ],
                        onSelected: (target) => update(() {
                          if (target != "icon") {
                            name = "";
                            revision++;
                          }
                          if (target != "name") kind = _Kind.original;
                          error = null;
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          switch (original) {
                            final draw? when icon.isEmpty => draw(40),
                            _ => customMark(icon, network, 52),
                          },
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name.isEmpty ? unnamed : name,
                                  style: text.titleMedium,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  "Only on this device",
                                  style: text.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: "Badge preview",
                            child: switch (original) {
                              final draw? when icon.isEmpty => draw(16),
                              _ => customMark(icon, network, 20),
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  label("Display name"),
                  TextFormField(
                    key: ValueKey(revision),
                    initialValue: name,
                    maxLength: 40,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: unnamed,
                      fillColor: scheme.surfaceContainerHighest,
                      counterText: "",
                    ),
                    onChanged: (v) => update(() => name = v.trim()),
                  ),
                  const SizedBox(height: 20),
                  label(original == null ? "Account icon" : "Icon"),
                  LayoutBuilder(
                    builder: (context, box) {
                      final bool compact =
                          box.maxWidth <
                          MediaQuery.textScalerOf(ctx).scale(290);
                      return SegmentedButton<_Kind>(
                        showSelectedIcon: false,
                        expandedInsets: EdgeInsets.zero,
                        selected: {kind},
                        style: SegmentedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(48, 52),
                          textStyle: const TextStyle(
                            fontFamily: textFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                          selectedBackgroundColor: scheme.primaryContainer,
                          selectedForegroundColor: scheme.onPrimaryContainer,
                        ),
                        segments: [
                          for (final item in _Kind.values)
                            ButtonSegment(
                              value: item,
                              tooltip: compact ? item.label : null,
                              label: compact
                                  ? (item == _Kind.original && original == null
                                        ? Mark(network, size: 20)
                                        : Icon(item.icon, size: 22))
                                  : Text(item.label),
                            ),
                        ],
                        onSelectionChanged: (v) => choose(v.single),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  if (kind == _Kind.original)
                    Row(
                      children: [
                        switch (original) {
                          final draw? => draw(24),
                          null => Mark(network, size: 24),
                        },
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            original == null
                                ? "Use the ${network.label} logo"
                                : "Use each network’s logo",
                            style: text.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  if (kind == _Kind.symbol) ...[
                    for (final start in [0, 4])
                      Row(
                        children: [
                          for (final i in [
                            start,
                            start + 1,
                            start + 2,
                            start + 3,
                          ])
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: IconButton(
                                  tooltip: _symbolNames[i],
                                  isSelected: symbol == _symbols[i],
                                  onPressed: () =>
                                      update(() => symbol = _symbols[i]),
                                  icon: Icon(_symbols[i], size: 24),
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(48, 50),
                                    backgroundColor: symbol == _symbols[i]
                                        ? color
                                        : scheme.surfaceContainerHigh,
                                    foregroundColor: symbol == _symbols[i]
                                        ? Colors.white
                                        : scheme.onSurface,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    side: symbol == _symbols[i]
                                        ? BorderSide(
                                            color: scheme.onSurface,
                                            width: 2,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 14),
                    label("Color"),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        for (final (i, shade) in _colors.indexed)
                          IconButton(
                            tooltip: _colorNames[i],
                            isSelected: shade == color,
                            onPressed: () => update(() => color = shade),
                            padding: const EdgeInsets.all(4),
                            icon: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: shade,
                                border: Border.all(
                                  width: shade == color ? 2 : 1,
                                  color: shade == color
                                      ? scheme.onSurface
                                      : scheme.outline,
                                ),
                              ),
                              child: SizedBox.square(
                                dimension: 40,
                                child: shade == color
                                    ? const Icon(
                                        Symbols.check_rounded,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (kind == _Kind.emoji)
                    TextFormField(
                      initialValue: emoji,
                      maxLength: 1,
                      textAlign: TextAlign.center,
                      inputFormatters: [LengthLimitingTextInputFormatter(1)],
                      style: const TextStyle(
                        fontFamily: emojiFamily,
                        fontSize: 28,
                      ),
                      decoration: InputDecoration(
                        hintText: "Enter one emoji",
                        hintStyle: text.bodyMedium,
                        counterText: "",
                        fillColor: scheme.surfaceContainerHighest,
                      ),
                      onChanged: (v) => update(() => emoji = v.trim()),
                    ),
                  if (kind == _Kind.image)
                    OutlinedButton.icon(
                      onPressed: pick,
                      icon: const Icon(Symbols.photo_library_rounded),
                      label: Text(
                        photo.isEmpty ? "Choose an image" : "Change image",
                        style: const TextStyle(fontFamily: textFamily),
                      ),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        error!,
                        style: text.bodyMedium?.copyWith(color: scheme.error),
                      ),
                    ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: saving || !valid ? null : save,
                    child: Text(saving ? "Saving…" : "Save changes"),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
