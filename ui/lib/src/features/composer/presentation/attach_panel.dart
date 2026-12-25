import "dart:async";
import "dart:io";
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:photo_manager/photo_manager.dart";
import "package:photo_manager_image_provider/photo_manager_image_provider.dart";

import "../../../app/theme.dart";
import "../../../components/knot_loader.dart";
import "../../../components/small_image.dart";
import "../../media/data/staged_drafts.dart" show DraftPick;
import "emoji_panel.dart" show panelHeight;

/// Whether a picked file is a video, by type or, where pickers leave the
/// type out, by extension.
bool isVideoPick(XFile x) =>
    x.mimeType?.startsWith("video/") ??
    RegExp(r"\.(mp4|m4v|mov|webm|3gp)$", caseSensitive: false).hasMatch(x.name);

/// The synthetic filename of a restored draft isn't a path. Read through
/// XFile so the preview always uses the bytes the send will use.
Widget pickThumb(XFile x, {double? size}) {
  final bool video = isVideoPick(x);
  final bool photo =
      x.mimeType?.startsWith("image/") == true ||
      RegExp(
        r"\.(png|jpe?g|gif|heic|webp|avif|bmp|heif)$",
        caseSensitive: false,
      ).hasMatch(x.name);
  Widget fallback(IconData icon) => Container(
    width: size,
    height: size,
    color: Colors.black87,
    alignment: Alignment.center,
    child: Icon(icon, color: Colors.white, size: 28),
  );
  if (video) return fallback(Symbols.play_circle_rounded);
  if (!photo) return fallback(Symbols.description_rounded);
  return HookBuilder(
    key: ObjectKey(x),
    builder: (context) {
      final Future<Uint8List> preview = useMemoized<Future<Uint8List>>(
        x.readAsBytes,
        [x],
      );
      final Uint8List? bytes = useFuture(preview, preserveState: false).data;
      if (bytes == null) return fallback(Symbols.image_rounded);
      return Image(
        image: SmallImage(bytes, side: 256, most: photoPixels),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback(Symbols.image_rounded),
      );
    },
  );
}

/// The staged row's height; the attach popover clears it.
const stagedHeight = 76.0;

/// Picked photos and videos waiting in the composer for a caption (stock2b,
/// 5): rounded thumbnails across the top of the field, each with an × that
/// drops it.
class StagedPicks extends StatelessWidget {
  const new({
    required this.picks,
    required this.onRemove,
    this.onReview,
    super.key,
  });

  final List<DraftPick> picks;
  final ValueChanged<DraftPick> onRemove;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext c) => SizedBox(
    height: stagedHeight,
    child: Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            children: [
              for (final pick in picks)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SizedBox.square(
                    dimension: 64,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Semantics(
                          label: pick.file.name,
                          image: true,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: pickThumb(pick.file),
                          ),
                        ),
                        Positioned(
                          top: 3,
                          right: 3,
                          child: Material(
                            color: Colors.black54,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => onRemove(pick),
                              child: Tooltip(
                                message: "Remove ${pick.file.name}",
                                child: const Padding(
                                  padding: EdgeInsets.all(3),
                                  child: Icon(
                                    Symbols.close_rounded,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (onReview != null)
          Padding(
            padding: const EdgeInsets.only(top: 12, right: 8),
            child: IconButton(
              tooltip: "Review attachments",
              onPressed: onReview,
              icon: const Icon(Symbols.edit_note_rounded),
            ),
          ),
      ],
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<DraftPick>("picks", picks))
      ..add(
        ObjectFlagProperty<ValueChanged<DraftPick>>.has("onRemove", onRemove),
      )
      ..add(ObjectFlagProperty<VoidCallback>.has("onReview", onReview));
  }
}

/// The locked attach panel (stock2b, 5): it takes the keyboard's place like
/// the emoji panel, and on a computer it opens as a popover from the add
/// button instead (Eli 12-03). A pill row of Camera, File, Location, Poll and
/// Contact, each a name under its icon so that five fit a phone, then a
/// three-column grid where picks are numbered in order; picked photos and
/// videos wait in the composer for a caption. Phones show recent ones; the web
/// and desktop have no photo library, so their grid holds the photos
/// browsed in this chat, behind a Browse tile.
class AttachPanel extends StatefulWidget {
  const new({
    required this.picks,
    required this.library,
    required this.onToggle,
    required this.onBrowse,
    required this.onAction,
    this.location = true,
    this.poll = false,
    super.key,
  });

  /// The chat's network carries location messages; without, the Location
  /// pill is left out (#402).
  final bool location;

  /// The chat can have a poll started in it (#237).
  final bool poll;

  /// Picked photos in order; their position is the number on the tile.
  final List<XFile> picks;

  /// Web and desktop: photos browsed in this chat, newest first.
  final List<XFile> library;
  final ValueChanged<XFile> onToggle;
  final VoidCallback onBrowse;

  /// Camera, File, Location, Poll or Contact.
  final ValueChanged<String> onAction;

  @override
  State<AttachPanel> createState() => _AttachPanelState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<XFile>("picks", picks))
      ..add(IterableProperty<XFile>("library", library))
      ..add(ObjectFlagProperty<ValueChanged<XFile>>.has("onToggle", onToggle))
      ..add(ObjectFlagProperty<VoidCallback>.has("onBrowse", onBrowse))
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onAction", onAction))
      ..add(DiagnosticsProperty<bool>("location", location))
      ..add(DiagnosticsProperty<bool>("poll", poll));
  }
}

/// Only phones expose a recent-photos library to Loom.
final bool _recent =
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class _AttachPanelState extends State<AttachPanel> {
  bool loading = _recent;
  bool access = false;
  List<AssetEntity> photos = [];

  /// Asset ID to the file path it was picked as, to number its tile.
  final paths = <String, String>{};
  String? error;

  @override
  void initState() {
    super.initState();
    if (_recent) unawaited(load(false));
  }

  Future<void> load(bool request) async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final PermissionState perm = request
          ? await PhotoManager.requestPermissionExtend()
          : await PhotoManager.getPermissionState(
              requestOption: const PermissionRequestOption(),
            );
      final List<AssetEntity> result = perm.hasAccess
          ? await PhotoManager.getAssetListRange(start: 0, end: 90)
          : <AssetEntity>[];
      if (mounted) {
        setState(() {
          photos = result;
          access = perm.hasAccess;
          if (request && !access) {
            error = "Access is off. Use Browse to choose photos instead.";
          }
        });
      }
    } on Object {
      if (mounted) setState(() => error = "Could not read recent photos.");
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> toggleAsset(AssetEntity a) async {
    final String? known = paths[a.id];
    if (known != null) {
      return widget.onToggle(widget.picks.firstWhere((p) => p.path == known));
    }
    try {
      final File? file = await a.file;
      if (!mounted || file == null) return;
      paths[a.id] = file.path;
      widget.onToggle(XFile(file.path));
    } on Object {
      if (mounted) setState(() => error = "This photo is not on this device.");
    }
  }

  int number(String? path) =>
      path == null ? 0 : widget.picks.indexWhere((p) => p.path == path) + 1;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final List<XFile> library = widget.library;
    // Browse comes first everywhere: on phones it opens the system photo
    // picker with multi-select, for older photos or limited access.
    final int count = 1 + (_recent ? photos.length : library.length);
    Widget tile({
      required Widget image,
      required int n,
      required VoidCallback onTap,
      required String label,
      bool video = false,
    }) => Semantics(
      label: label,
      selected: n > 0,
      button: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            if (video)
              const Positioned(
                left: 6,
                bottom: 6,
                child: Icon(
                  Symbols.videocam_rounded,
                  size: 18,
                  color: Colors.white,
                  shadows: [Shadow(blurRadius: 4)],
                ),
              ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: onTap),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: IgnorePointer(
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: n > 0 ? s.primary : Colors.black26,
                    border: n > 0
                        ? null
                        : Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: n > 0
                      ? Text(
                          "$n",
                          style: type(
                            12,
                            FontWeight.w700,
                            s.onPrimary,
                          ).copyWith(height: 1),
                        )
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return ColoredBox(
      color: s.surfaceContainerLow,
      child: SizedBox(
        height: panelHeight,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 384),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Column(
                children: [
                  Material(
                    color: s.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: Row(
                      children: [
                        for (final (name, icon) in [
                          const ("Camera", Symbols.photo_camera_rounded),
                          const ("File", Symbols.description_rounded),
                          if (widget.location)
                            const ("Location", Symbols.location_on_rounded),
                          if (widget.poll)
                            const ("Poll", Symbols.ballot_rounded),
                          const ("Contact", Symbols.contact_page_rounded),
                        ])
                          Expanded(
                            child: Tooltip(
                              message: name,
                              child: InkWell(
                                onTap: () => widget.onAction(name),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 8,
                                  ),
                                  child: Column(
                                    spacing: 2,
                                    children: [
                                      Icon(icon, size: 20, color: s.onSurface),
                                      // A long name in large text shrinks to
                                      // its place, and the row stays level.
                                      SizedBox(
                                        height: MediaQuery.textScalerOf(c)
                                            .scale(16),
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            name,
                                            style: type(
                                              12,
                                              FontWeight.w500,
                                              s.onSurface,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        error!,
                        style: type(13, FontWeight.w400, s.error),
                      ),
                    ),
                  if (_recent && !loading && !access)
                    TextButton(
                      onPressed: () => load(true),
                      child: const Text("Allow access to recent photos"),
                    )
                  else
                    const SizedBox(height: 10),
                  Expanded(
                    child: _recent && photos.isEmpty && loading
                        ? const Center(child: KnotLoader())
                        : GridView.builder(
                            padding: const EdgeInsets.only(bottom: 12),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 4,
                                  mainAxisSpacing: 4,
                                ),
                            itemCount: count,
                            itemBuilder: (c, i) {
                              if (_recent && i > 0) {
                                final AssetEntity a = photos[i - 1];
                                final video = a.type == AssetType.video;
                                return tile(
                                  label: video
                                      ? "Recent video $i"
                                      : "Recent photo $i",
                                  video: video,
                                  n: number(paths[a.id]),
                                  onTap: () => unawaited(toggleAsset(a)),
                                  image: AssetEntityImage(
                                    a,
                                    isOriginal: false,
                                    thumbnailSize: const ThumbnailSize.square(
                                      384,
                                    ),
                                    fit: BoxFit.cover,
                                  ),
                                );
                              }
                              if (i == 0) {
                                return Material(
                                  color: s.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(6),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: widget.onBrowse,
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      spacing: 6,
                                      children: [
                                        Icon(
                                          Symbols.add_photo_alternate_rounded,
                                          size: 28,
                                          color: s.onSurface,
                                        ),
                                        Text(
                                          "Browse",
                                          style: type(
                                            13,
                                            FontWeight.w500,
                                            s.onSurface,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }
                              final XFile x = library[i - 1];
                              return tile(
                                label: x.name,
                                n: number(x.path),
                                onTap: () => widget.onToggle(x),
                                image: pickThumb(x),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("loading", loading))
      ..add(DiagnosticsProperty<bool>("access", access))
      ..add(IterableProperty<AssetEntity>("photos", photos))
      ..add(DiagnosticsProperty<Map<String, String>>("paths", paths))
      ..add(StringProperty("error", error));
  }
}
