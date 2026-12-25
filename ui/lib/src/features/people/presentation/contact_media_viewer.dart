import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        FlagProperty,
        StringProperty,
        Uint8List,
        defaultTargetPlatform,
        kIsWeb,
        listEquals;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/photo.dart";
import "../../../components/small_image.dart";
import "../../networks/registry.dart" show roomMapProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../application/address_book.dart";
import "contact_backdrop.dart";

enum ContactMediaKind { avatar, banner }

/// Fullscreen viewer and editor for a contact's photo or banner. There is no
/// separate edit step (#405): the choices sit under the picture, swiping the
/// picture left and right moves between them, every change is saved as it is
/// made, and the X at the top closes.
class ContactMediaViewer extends ConsumerStatefulWidget {
  const new avatar({required this.contact, super.key})
    : kind = ContactMediaKind.avatar;

  const new banner({required this.contact, super.key})
    : kind = ContactMediaKind.banner;

  /// The pager that swipes between a contact's photo choices.
  static const Key pagerKey = ValueKey("contact-photo-pager");

  final Contact contact;
  final ContactMediaKind kind;

  @override
  ConsumerState<ContactMediaViewer> createState() => _ContactMediaViewerState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(EnumProperty<ContactMediaKind>("kind", kind));
  }
}

/// One photo the contact can wear: uploaded bytes, the phone's contact
/// photo, or a linked account's avatar.
typedef _LinkedAvatarOption = ({
  String key,
  String label,
  Uint8List? bytes,
  String? source,
});

const _customKey = "custom";

/// The size the contact page shows a photo at, so the viewer and the edit
/// page can open on the bytes already on screen there.
const contactPhotoSize = 86.0;

class _ContactMediaViewerState extends ConsumerState<ContactMediaViewer> {
  PageController? _pages;
  List<String> _keys = const [];

  /// The choice the pager rests on. Null until the first build reads what
  /// is saved.
  String? _shownKey;

  /// The choice on screen when the viewer opened.
  String? _openedOn;

  bool _busy = false;
  String? _statusMessage;

  bool get _canUseCamera =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  String _contactId(AddressBook book) => book.store.root(widget.contact.id);

  Contact _liveContact(AddressBook book) {
    final String id = _contactId(book);
    return book.cards.where((c) => c.id == id).firstOrNull ?? widget.contact;
  }

  List<_LinkedAvatarOption> _avatarOptions(
    AddressBook book,
    Contact p,
    Map<String, RoomSummary> rooms,
    Control prefs,
  ) {
    final String id = _contactId(book);
    final options = <_LinkedAvatarOption>[];
    // Still offered while another photo is in use: swiping away from an
    // upload only stops using it.
    final Uint8List? custom = book.uploadedAvatar(id);
    if (custom != null) {
      options.add((
        key: _customKey,
        label: "Custom photo",
        bytes: custom,
        source: null,
      ));
    }
    for (final String member in book.members[id] ?? [id]) {
      final Uint8List? bytes = book.memberPhoto(member);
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
    for (final Endpoint route in p.routes) {
      final String? src = rooms[route.roomId]?.avatar;
      if (src != null && src.isNotEmpty && seenSources.add(src)) {
        options.add((
          key: "src:$src",
          label: prefs.label(route.roomId, route.network.label),
          bytes: null,
          source: src,
        ));
      }
    }
    // A chosen account photo whose chat is not loaded (yet) is still the
    // photo in use.
    final String? chosen = book.avatarSource(id);
    if (chosen != null && seenSources.add(chosen)) {
      options.add((
        key: "src:$chosen",
        label: "Linked account",
        bytes: null,
        source: chosen,
      ));
    }
    return options;
  }

  /// The photo used when nothing is chosen: the phone's, else the first
  /// linked account's, as [Avatar] picks it.
  String? _defaultKey(List<_LinkedAvatarOption> options) =>
      options.where((o) => o.key != _customKey).firstOrNull?.key;

  String? _savedKey(AddressBook book, List<_LinkedAvatarOption> options) {
    final String id = _contactId(book);
    if (book.customAvatar(id) != null) return _customKey;
    if (book.avatarSource(id) case final source?) return "src:$source";
    return _defaultKey(options);
  }

  /// Saves the choice the pager came to rest on.
  Future<void> _saveShown() async {
    final LoomSession session = ref.read(currentSessionProvider);
    final AddressBook book = ref.read(addressBookProvider(session));
    final List<_LinkedAvatarOption> options = _avatarOptions(
      book,
      _liveContact(book),
      ref.read(roomMapProvider(session)).value ?? const {},
      ref.read(controlProvider(session)),
    );
    final _LinkedAvatarOption? shown = options
        .where((o) => o.key == _shownKey)
        .firstOrNull;
    if (shown == null || shown.key == _savedKey(book, options)) return;
    final String id = _contactId(book);
    if (shown.key == _customKey) {
      await book.setAvatarBytes(id, shown.bytes!);
    } else if (shown.key == _defaultKey(options)) {
      await book.resetAvatar(id);
    } else if (shown.source case final source?) {
      await book.setAvatarSource(id, source);
    }
  }

  void _showChoice(int index) {
    final PageController? pages = _pages;
    if (pages == null || !pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(index);
    } else {
      pages.animateToPage(
        index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _pickAvatar(ImageSource source) async {
    final LoomSession session = ref.read(currentSessionProvider);
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final XFile? file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 640,
        imageQuality: 82,
      );
      if (file == null || !mounted) return;
      final Uint8List bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      final AddressBook book = ref.read(addressBookProvider(session));
      // Stored before the rebuild, so the new photo is a choice to rest on.
      final Future<void> saved = book.setAvatarBytes(_contactId(book), bytes);
      setState(() => _shownKey = _customKey);
      await saved;
    } on Object {
      if (mounted) {
        setState(() => _statusMessage = "Couldn’t read that photo.");
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeCustomAvatar() async {
    final LoomSession session = ref.read(currentSessionProvider);
    final AddressBook book = ref.read(addressBookProvider(session));
    setState(() => _shownKey = null);
    await book.removeAvatarUpload(_contactId(book));
  }

  Future<void> _pickBanner() async {
    final LoomSession session = ref.read(currentSessionProvider);
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final XFile? file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 78,
      );
      if (file == null || !mounted) return;
      final Uint8List bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      final AddressBook book = ref.read(addressBookProvider(session));
      await book.setBanner(_contactId(book), bytes);
    } on Object {
      if (mounted) {
        setState(() => _statusMessage = "Couldn’t read that image.");
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final AddressBook book = ref.watch(addressBookProvider(session));
    final Map<String, RoomSummary> rooms =
        ref.watch(roomMapProvider(session)).value ?? const {};
    final Control prefs = ref.watch(controlProvider(session));
    final String id = _contactId(book);
    final Contact p = _liveContact(book);
    final isBanner = widget.kind == ContactMediaKind.banner;
    final Duration dur = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);

    final page = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: cs.surface.withValues(alpha: 0),
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leading: IconButton(
          tooltip: "Close",
          icon: const Icon(Symbols.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        centerTitle: true,
        title: Text(
          isBanner ? "Banner" : p.name,
          style: type(16, FontWeight.w600, cs.onSurface),
        ),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 32),
            child: ConstrainedBox(
              // The full width, so the picture sits on the screen's centre
              // line and not against the left edge.
              constraints: BoxConstraints(
                minWidth: constraints.maxWidth,
                minHeight: math.max(0, constraints.maxHeight - 32),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: isBanner
                    ? _bannerBody(context, book, p, id)
                    : _avatarBody(
                        context,
                        book,
                        p,
                        rooms,
                        prefs,
                        dur,
                        constraints.maxWidth,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return ContactBackdrop(contact: p, child: page);
  }

  Widget? _status(BuildContext context) {
    final String? msg = _statusMessage;
    if (msg == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
      child: Text(
        msg,
        style: type(13, FontWeight.w500, Theme.of(context).colorScheme.error),
        textAlign: TextAlign.center,
      ),
    );
  }

  /// The options under the picture, at a readable width on a wide screen.
  Widget _below(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: children,
      ),
    ),
  );

  List<Widget> _avatarBody(
    BuildContext context,
    AddressBook book,
    Contact p,
    Map<String, RoomSummary> rooms,
    Control prefs,
    Duration dur,
    double width,
  ) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<_LinkedAvatarOption> options = _avatarOptions(
      book,
      p,
      rooms,
      prefs,
    );
    final List<String> keys = [for (final o in options) o.key];
    if (!keys.contains(_shownKey)) _shownKey = _savedKey(book, options);
    _openedOn ??= _shownKey;
    final int index = math.max(0, keys.indexOf(_shownKey ?? ""));
    final PageController pages = _pages ??= PageController(initialPage: index);
    if (!listEquals(keys, _keys)) {
      // A choice arrived or left (a chat loaded, a photo was picked or
      // removed): stay on the same photo, wherever it now sits.
      _keys = keys;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !pages.hasClients) return;
        final int at = math.max(0, _keys.indexOf(_shownKey ?? ""));
        if (pages.page?.round() != at) pages.jumpToPage(at);
      });
    }
    final double diameter = math.min<double>(288, math.max(120, width - 88));
    final _LinkedAvatarOption? shown = options.elementAtOrNull(index);

    return [
      SizedBox(
        height: diameter + 72,
        child: NotificationListener<ScrollEndNotification>(
          onNotification: (_) {
            unawaited(_saveShown());
            return false;
          },
          child: PageView.builder(
            key: ContactMediaViewer.pagerKey,
            controller: pages,
            clipBehavior: Clip.none,
            itemCount: math.max(1, options.length),
            onPageChanged: (i) {
              final String? key = _keys.elementAtOrNull(i);
              if (key != null && key != _shownKey) {
                setState(() => _shownKey = key);
              }
            },
            itemBuilder: (context, i) => Center(
              child: _photo(context, p, options.elementAtOrNull(i), diameter),
            ),
          ),
        ),
      ),
      if (shown != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: AnimatedSwitcher(
            duration: dur,
            child: Text(
              shown.label,
              key: ValueKey(shown.key),
              style: type(13, FontWeight.w400, cs.onSurfaceVariant),
            ),
          ),
        ),
      ?_status(context),
      _below([
        if (options.length > 1)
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
                for (final (i, opt) in options.indexed)
                  _LinkedAvatarChoice(
                    option: opt,
                    selected: opt.key == _shownKey,
                    onTap: () => _showChoice(i),
                  ),
              ],
            ),
          ),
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
            if (_shownKey == _customKey)
              _ActionRow(
                icon: Symbols.delete_rounded,
                iconColor: cs.error,
                label: "Remove custom photo",
                danger: true,
                onTap: () => unawaited(_removeCustomAvatar()),
              ),
          ],
        ),
      ]),
    ];
  }

  /// One choice at full size. A contact with no photo anywhere shows its
  /// usual avatar.
  Widget _photo(
    BuildContext context,
    Contact p,
    _LinkedAvatarOption? option,
    double diameter,
  ) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Widget inner;
    if (option == null) {
      inner = Avatar(p, size: diameter, badges: false);
    } else if (option.bytes case final bytes?) {
      inner = ClipOval(
        child: Image(
          image: SmallImage(
            bytes,
            side: (diameter * MediaQuery.devicePixelRatioOf(context)).ceil(),
          ),
          width: diameter,
          height: diameter,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    } else {
      inner = ClipOval(
        child: ColoredBox(
          color: cs.surfaceContainerHighest,
          child: MatrixPhoto(
            source: option.source,
            size: diameter,
            // The photo this opened on is already on the contact page.
            shownAt: option.key == _openedOn ? contactPhotoSize : null,
            // Never a letter while the photo loads (#405).
            fallback: SizedBox.square(dimension: diameter),
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: inner,
    );
  }

  List<Widget> _bannerBody(
    BuildContext context,
    AddressBook book,
    Contact p,
    String id,
  ) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Uint8List? shown = book.banner(id);
    final Color hue = nameHue(p.id);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 48,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: shown != null
                    ? Image(
                        image: SmallImage(shown, side: 1200),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      )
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
                                style: type(
                                  13,
                                  FontWeight.w500,
                                  cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
      ?_status(context),
      _below([
        _ActionCard(
          rows: [
            _ActionRow(
              icon: Symbols.photo_library_rounded,
              iconColor: cs.primary,
              label: "Choose from library",
              onTap: () => unawaited(_pickBanner()),
            ),
            if (shown != null)
              _ActionRow(
                icon: Symbols.delete_rounded,
                iconColor: cs.error,
                label: "Remove banner (use gradient)",
                danger: true,
                onTap: () => unawaited(book.setBanner(id, null)),
              ),
          ],
        ),
      ]),
    ];
  }
}

class _LinkedAvatarChoice extends StatelessWidget {
  const new({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final _LinkedAvatarOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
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
                      ? Image(
                          image: SmallImage(option.bytes!, side: 144),
                          fit: BoxFit.cover,
                        )
                      : MatrixPhoto(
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
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color divider = cs.outlineVariant.withValues(alpha: 0.35);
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
    final ColorScheme cs = Theme.of(context).colorScheme;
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
