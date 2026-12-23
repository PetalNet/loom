import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        FlagProperty,
        StringProperty,
        Uint8List,
        defaultTargetPlatform,
        kIsWeb;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/photo.dart";
import "../../networks/registry.dart" show roomMapProvider;
import "../../session/domain/session.dart";
import "../application/address_book.dart";
import "contact_backdrop.dart";

enum ContactMediaKind { avatar, banner }

/// Fullscreen viewer & inline editor for a contact's circular avatar or
/// full-bleed banner. Pressing "Edit photo" / "Edit banner" smoothly scales
/// the preview down and reveals options below — zero bottom drawers.
class ContactMediaViewer extends ConsumerStatefulWidget {
  const new avatar({
    required this.session,
    required this.contact,
    this.startEditing = false,
    super.key,
  }) : kind = ContactMediaKind.avatar;

  const new banner({
    required this.session,
    required this.contact,
    this.startEditing = false,
    super.key,
  }) : kind = ContactMediaKind.banner;

  final LoomSession session;
  final Contact contact;
  final ContactMediaKind kind;
  final bool startEditing;

  @override
  ConsumerState<ContactMediaViewer> createState() => _ContactMediaViewerState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(EnumProperty<ContactMediaKind>("kind", kind))
      ..add(
        FlagProperty("startEditing", value: startEditing, ifTrue: "editing"),
      );
  }
}

sealed class _AvatarDraft {
  const new();
}

final class _AvatarUnchanged extends _AvatarDraft {
  const new();
}

final class _AvatarBytes extends _AvatarDraft {
  const new(this.bytes, this.label);
  final Uint8List bytes;
  final String label;
}

final class _AvatarSource extends _AvatarDraft {
  const new(this.source, this.label);
  final String source;
  final String label;
}

final class _AvatarReset extends _AvatarDraft {
  const new();
}

typedef _LinkedAvatarOption = ({
  String key,
  String label,
  Uint8List? bytes,
  String? source,
});

class _ContactMediaViewerState extends ConsumerState<ContactMediaViewer> {
  late bool _editing = widget.startEditing;
  _AvatarDraft _avatarDraft = const _AvatarUnchanged();
  Uint8List? _bannerDraftBytes;
  bool _bannerDraftRemoved = false;
  bool _busy = false;
  String? _statusMessage;

  bool get _canUseCamera =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String _contactId(AddressBook book) => book.store.root(widget.contact.id);

  Contact _liveContact(AddressBook book) {
    final id = _contactId(book);
    return book.cards.where((c) => c.id == id).firstOrNull ?? widget.contact;
  }

  List<_LinkedAvatarOption> _linkedAvatarOptions(
    AddressBook book,
    Contact p,
    Map<String, RoomSummary> rooms,
  ) {
    final id = _contactId(book);
    final options = <_LinkedAvatarOption>[];
    for (final member in book.members[id] ?? [id]) {
      final bytes = book.memberPhoto(member);
      if (bytes != null) {
        options.add((
          key: "phone:$member",
          label: "Phone",
          bytes: bytes,
          source: null,
        ));
        break;
      }
    }
    final seenSources = <String>{};
    for (final route in p.routes) {
      final src = rooms[route.roomId]?.avatar;
      if (src != null && src.isNotEmpty && seenSources.add(src)) {
        options.add((
          key: "src:$src",
          label: route.network.label,
          bytes: null,
          source: src,
        ));
      }
    }
    return options;
  }

  Future<void> _pickAvatar(ImageSource source) async {
    if (_busy) return;
    setState(() => _statusMessage = null);
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 640,
        imageQuality: 82,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      setState(() {
        _avatarDraft = _AvatarBytes(bytes, "Custom photo");
      });
    } on Object {
      if (mounted) {
        setState(() => _statusMessage = "Couldn’t read that photo.");
      }
    }
  }

  Future<void> _pickBanner() async {
    if (_busy) return;
    setState(() => _statusMessage = null);
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 78,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      setState(() {
        _bannerDraftBytes = bytes;
        _bannerDraftRemoved = false;
      });
    } on Object {
      if (mounted) {
        setState(() => _statusMessage = "Couldn’t read that image.");
      }
    }
  }

  void _cancelEditing() {
    if (widget.startEditing) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _editing = false;
      _avatarDraft = const _AvatarUnchanged();
      _bannerDraftBytes = null;
      _bannerDraftRemoved = false;
      _statusMessage = null;
    });
  }

  Future<void> _commit() async {
    if (_busy) return;
    final book = ref.read(addressBookProvider(widget.session));
    final id = _contactId(book);
    setState(() => _busy = true);
    try {
      if (widget.kind == ContactMediaKind.banner) {
        if (_bannerDraftRemoved) {
          await book.setBanner(id, null);
        } else if (_bannerDraftBytes case final bytes?) {
          await book.setBanner(id, bytes);
        }
      } else {
        switch (_avatarDraft) {
          case _AvatarUnchanged():
            break;
          case _AvatarBytes(:final bytes):
            await book.setAvatarBytes(id, bytes);
          case _AvatarSource(:final source):
            await book.setAvatarSource(id, source);
          case _AvatarReset():
            await book.resetAvatar(id);
        }
      }
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final book = ref.watch(addressBookProvider(widget.session));
    final rooms = ref.watch(roomMapProvider(widget.session));
    final id = _contactId(book);
    final p = _liveContact(book);
    final isBanner = widget.kind == ContactMediaKind.banner;
    final dur = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 280);

    final page = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: cs.surface.withValues(alpha: 0),
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leadingWidth: _editing ? 88 : 56,
        leading: _editing
            ? Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy ? null : _cancelEditing,
                    child: const Text("Cancel"),
                  ),
                ),
              )
            : IconButton(
                tooltip: "Close",
                icon: const Icon(Symbols.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
        centerTitle: true,
        title: Text(
          isBanner ? "Banner" : p.name,
          style: type(16, FontWeight.w600, cs.onSurface),
        ),
        actions: [
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(68, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                ),
                onPressed: _busy ? null : _commit,
                child: const Text("Done"),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(22, _editing ? 12 : 0, 22, 32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: _editing ? 0 : constraints.maxHeight - 32,
              ),
              child: Column(
                mainAxisAlignment: _editing
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  if (isBanner)
                    _buildBannerPreview(context, book, p, id, dur)
                  else
                    _buildAvatarPreview(context, book, p, id, dur),
                  const SizedBox(height: 22),
                  if (_statusMessage case final msg?) ...[
                    Text(
                      msg,
                      style: type(13, FontWeight.w500, cs.error),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                  ],
                  AnimatedSwitcher(
                    duration: dur,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _editing
                        ? isBanner
                              ? _buildBannerEditor(context, book, id)
                              : _buildAvatarEditor(context, book, p, id, rooms)
                        : _buildViewFooter(context, book, p, id, isBanner),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return ContactBackdrop(
      session: widget.session,
      contact: p,
      child: page,
    );
  }

  Widget _buildAvatarPreview(
    BuildContext context,
    AddressBook book,
    Contact p,
    String id,
    Duration dur,
  ) {
    final cs = Theme.of(context).colorScheme;
    final diameter = _editing ? 176.0 : 288.0;
    Widget inner;
    switch (_avatarDraft) {
      case _AvatarBytes(:final bytes):
        inner = ClipOval(
          child: Image.memory(
            bytes,
            width: diameter,
            height: diameter,
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
        );
      case _AvatarSource(:final source):
        inner = ClipOval(
          child: Container(
            width: diameter,
            height: diameter,
            color: cs.surfaceContainerHighest,
            alignment: Alignment.center,
            child: MatrixPhoto(
              session: widget.session,
              source: source,
              size: diameter,
              fallback: Avatar(p, size: diameter, badges: false),
            ),
          ),
        );
      case _AvatarReset():
        final fallback = _defaultAvatarWidget(book, p, id, diameter);
        inner = ClipOval(child: fallback);
      case _AvatarUnchanged():
        inner = Avatar(p, size: diameter, badges: false);
    }

    return AnimatedContainer(
      duration: dur,
      curve: Curves.easeOutCubic,
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 48,
            offset: const Offset(0, 20),
          ),
        ],
      ),
      child: inner,
    );
  }

  Widget _defaultAvatarWidget(
    AddressBook book,
    Contact p,
    String id,
    double size,
  ) {
    for (final member in book.members[id] ?? [id]) {
      final bytes = book.memberPhoto(member);
      if (bytes != null) {
        return Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
        );
      }
    }
    return Avatar(p, size: size, badges: false);
  }

  Widget _buildBannerPreview(
    BuildContext context,
    AddressBook book,
    Contact p,
    String id,
    Duration dur,
  ) {
    final cs = Theme.of(context).colorScheme;
    final existing = book.banner(id);
    final shown = _bannerDraftRemoved ? null : (_bannerDraftBytes ?? existing);
    final hue = nameHue(p.id);

    return AnimatedContainer(
      duration: dur,
      curve: Curves.easeOutCubic,
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_editing ? 20 : 24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.48),
            blurRadius: 48,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_editing ? 20 : 24),
        child: AspectRatio(
          aspectRatio: _editing ? 2.35 : 16 / 9,
          child: shown != null
              ? Image.memory(shown, fit: BoxFit.cover, gaplessPlayback: true)
              : DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.65),
                      radius: 1.15,
                      colors: [
                        hue.withValues(alpha: 0.34),
                        cs.surfaceContainer,
                      ],
                    ),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Icon(
                          Symbols.panorama_rounded,
                          size: 32,
                          color: cs.onSurfaceVariant,
                        ),
                        Text(
                          "Ambient gradient",
                          style: type(13, FontWeight.w500, cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildViewFooter(
    BuildContext context,
    AddressBook book,
    Contact p,
    String id,
    bool isBanner,
  ) {
    final cs = Theme.of(context).colorScheme;
    final subtitle = isBanner
        ? (book.banner(id) != null ? "Custom banner" : "Ambient gradient")
        : book.customAvatar(id) != null
        ? "Custom photo"
        : book.avatarSource(id) != null
        ? "Linked account photo"
        : "Contact photo";

    return Column(
      key: const ValueKey("view-footer"),
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        Text(subtitle, style: type(13, FontWeight.w400, cs.onSurfaceVariant)),
        FilledButton.tonalIcon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 22),
            backgroundColor: cs.surfaceContainerHigh,
            foregroundColor: cs.onSurface,
          ),
          onPressed: () => setState(() => _editing = true),
          icon: const Icon(Symbols.edit_rounded, size: 18),
          label: Text(isBanner ? "Edit banner" : "Edit photo"),
        ),
      ],
    );
  }

  Widget _buildAvatarEditor(
    BuildContext context,
    AddressBook book,
    Contact p,
    String id,
    Map<String, RoomSummary> rooms,
  ) {
    final cs = Theme.of(context).colorScheme;
    final options = _linkedAvatarOptions(book, p, rooms);
    final hasCustom = switch (_avatarDraft) {
      _AvatarUnchanged() => book.hasAvatarOverride(id),
      _AvatarReset() => false,
      _AvatarBytes() || _AvatarSource() => true,
    };
    final activeSource = switch (_avatarDraft) {
      _AvatarSource(:final source) => source,
      _AvatarUnchanged() => book.avatarSource(id),
      _ => null,
    };

    return Column(
      key: const ValueKey("avatar-editor"),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        if (options.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              "From linked accounts",
              style: type(13, FontWeight.w600, cs.primary),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceAround,
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final opt in options)
                  _LinkedAvatarChoice(
                    session: widget.session,
                    option: opt,
                    selected:
                        (opt.source != null && activeSource == opt.source) ||
                        (opt.bytes != null &&
                            _avatarDraft is _AvatarBytes &&
                            (_avatarDraft as _AvatarBytes).bytes == opt.bytes),
                    onTap: () => setState(() {
                      if (opt.source case final src?) {
                        _avatarDraft = _AvatarSource(src, opt.label);
                      } else if (opt.bytes case final bytes?) {
                        _avatarDraft = _AvatarBytes(bytes, opt.label);
                      }
                    }),
                  ),
              ],
            ),
          ),
        ],
        _ActionCard(
          rows: [
            _ActionRow(
              icon: Symbols.photo_library_rounded,
              iconColor: cs.primary,
              label: "Choose from library",
              onTap: () => unawaited(_pickAvatar(ImageSource.gallery)),
            ),
            if (_canUseCamera)
              _ActionRow(
                icon: Symbols.photo_camera_rounded,
                iconColor: cs.primary,
                label: "Take photo",
                onTap: () => unawaited(_pickAvatar(ImageSource.camera)),
              ),
            if (hasCustom)
              _ActionRow(
                icon: Symbols.delete_rounded,
                iconColor: cs.error,
                label: "Reset to default photo",
                danger: true,
                onTap: () =>
                    setState(() => _avatarDraft = const _AvatarReset()),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildBannerEditor(BuildContext context, AddressBook book, String id) {
    final cs = Theme.of(context).colorScheme;
    final hasBanner =
        !_bannerDraftRemoved &&
        (_bannerDraftBytes != null || book.banner(id) != null);

    return Column(
      key: const ValueKey("banner-editor"),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _ActionCard(
          rows: [
            _ActionRow(
              icon: Symbols.photo_library_rounded,
              iconColor: cs.primary,
              label: "Choose from library",
              onTap: () => unawaited(_pickBanner()),
            ),
            if (hasBanner)
              _ActionRow(
                icon: Symbols.delete_rounded,
                iconColor: cs.error,
                label: "Remove banner (use gradient)",
                danger: true,
                onTap: () => setState(() {
                  _bannerDraftBytes = null;
                  _bannerDraftRemoved = true;
                }),
              ),
          ],
        ),
      ],
    );
  }
}

class _LinkedAvatarChoice extends StatelessWidget {
  const new({
    required this.session,
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final LoomSession session;
  final _LinkedAvatarOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: selected
                    ? Border.all(color: cs.primary, width: 2.5)
                    : Border.all(color: Colors.transparent, width: 2.5),
              ),
              child: ClipOval(
                child: SizedBox.square(
                  dimension: 46,
                  child: option.bytes != null
                      ? Image.memory(option.bytes!, fit: BoxFit.cover)
                      : MatrixPhoto(
                          session: session,
                          source: option.source,
                          size: 46,
                          fallback: ColoredBox(
                            color: cs.surfaceContainerHighest,
                            child: Icon(
                              Symbols.person_rounded,
                              size: 22,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                ),
              ),
            ),
            Text(
              option.label,
              style: type(
                11.5,
                selected ? FontWeight.w600 : FontWeight.w400,
                selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("label", option.label))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(DiagnosticsProperty<VoidCallback>("onTap", onTap));
  }
}

class _ActionCard extends StatelessWidget {
  const new({required this.rows});
  final List<_ActionRow> rows;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final divider = cs.outlineVariant.withValues(alpha: 0.35);
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            rows[i],
            if (i < rows.length - 1)
              Divider(height: 1, thickness: 1, color: divider),
          ],
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<List<_ActionRow>>("rows", rows));
  }
}

class _ActionRow extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          spacing: 12,
          children: [
            Icon(icon, size: 20, color: iconColor),
            Expanded(
              child: Text(
                label,
                style: type(
                  15,
                  FontWeight.w500,
                  danger ? cs.error : cs.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(ColorProperty("iconColor", iconColor))
      ..add(StringProperty("label", label))
      ..add(FlagProperty("danger", value: danger, ifTrue: "danger"))
      ..add(DiagnosticsProperty<VoidCallback>("onTap", onTap));
  }
}
