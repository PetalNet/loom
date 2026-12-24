// The Matrix room items of a chat's details page (#244): whether it is
// encrypted, its topic, and renaming it, changing its photo and inviting
// someone. The page itself is the contact profile.
import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderListenable;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/pick_photo.dart";
import "../../../components/unfold.dart";
import "../../conversation/application/room_details.dart";
import "../../conversation/domain/chat_trust.dart";
import "../../conversation/presentation/trust_lock.dart";
import "../../inbox/data/room_list.dart" show roomsFromCacheProvider;
import "../../networks/registry.dart";
import "../../session/domain/session.dart";

/// Who can read the room, said plainly at the top of its page, and its topic
/// under that.
///
/// The encryption line is only for a room on Matrix itself ([encryption]):
/// a bridged chat's Matrix room says nothing about the network beyond the
/// bridge. It is the lock of the chat's header in words (#414), read from the
/// same place, so the two never disagree. The topic is whatever someone in
/// the room wrote, so it is drawn as plain text: no links, no formatting.
/// With nothing to show the card takes no room, and a topic that arrives
/// opens it rather than popping in.
class RoomAboutCard extends HookConsumerWidget {
  const new({
    required this.session,
    required this.roomId,
    required this.encryption,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final LoomSession session;
  final String roomId;
  final bool encryption;

  /// Around the card, and gone with it.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final ProviderListenable<RoomSummary?> row = roomMapProvider(session)
        .select((rooms) => rooms[roomId]);
    final bool known = encryption && ref.watch(row) != null;
    final ChatTrust? trust = encryption
        ? watchChatTrust(
            ref,
            session,
            ref.watch(row),
            cached: ref.watch(roomsFromCacheProvider(session)),
          )
        : null;
    final String? topic = ref
        .watch(roomDetailsProvider((session, roomId)))
        .value
        ?.topic;
    // What each part showed stays drawn while it folds away, except that
    // nothing is claimed any more for a room that is gone.
    final ObjectRef<String?> keptTopic = useRef<String?>(null);
    if (topic != null) keptTopic.value = topic;
    final ObjectRef<bool> drawn = useRef(false);
    if (known) drawn.value = true;
    final ChatTrust? lock = drawn.value ? trust : null;
    return Unfold(
      open: known || topic != null,
      child: Padding(
        padding: padding,
        child: Material(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (lock != null) _Encryption(lock),
              Unfold(
                open: topic != null,
                child: _Topic(keptTopic.value ?? "", divided: lock != null),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("roomId", roomId))
      ..add(FlagProperty("encryption", value: encryption, ifTrue: "shown"))
      ..add(DiagnosticsProperty<EdgeInsets>("padding", padding));
  }
}

class _Encryption extends StatelessWidget {
  const new(this.trust);
  final ChatTrust trust;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
        child: Row(
          spacing: 14,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                shape: BoxShape.circle,
              ),
              child: TrustIcon(trust.level, size: 20),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    trust.title,
                    style: type(
                      15,
                      FontWeight.w600,
                      trust.level == TrustLevel.exposed
                          ? cs.error
                          : cs.onSurface,
                    ),
                  ),
                  Text(
                    trust.summary,
                    style: type(13, FontWeight.w400, cs.onSurfaceVariant),
                  ),
                ],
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
    properties.add(DiagnosticsProperty<ChatTrust>("trust", trust));
  }
}

/// A topic, cut to a few lines until it is tapped.
class _Topic extends StatefulWidget {
  const new(this.topic, {required this.divided});
  final String topic;

  /// Whether a line above it sets it off from the encryption row.
  final bool divided;

  @override
  State<_Topic> createState() => _TopicState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("topic", topic))
      ..add(FlagProperty("divided", value: divided, ifTrue: "divided"));
  }
}

class _TopicState extends State<_Topic> {
  static const _lines = 4;
  bool _open = false;

  @override
  void didUpdateWidget(_Topic old) {
    super.didUpdateWidget(old);
    if (old.topic != widget.topic) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final TextStyle style = type(
      14,
      FontWeight.w400,
      cs.onSurface,
    ).copyWith(height: 1.4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.divided)
          Divider(
            height: 1,
            indent: 16,
            endIndent: 16,
            color: cs.outlineVariant,
          ),
        LayoutBuilder(
          builder: (context, box) {
            final measure = TextPainter(
              text: TextSpan(text: widget.topic, style: style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: _lines,
            )..layout(maxWidth: box.maxWidth - 32);
            final bool long = measure.didExceedMaxLines;
            measure.dispose();
            final body = Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text("Topic", style: type(12.5, FontWeight.w600, cs.primary)),
                  // The words and the card's height change together.
                  AnimatedSize(
                    duration: context.motion,
                    curve: Unfold.curve,
                    alignment: Alignment.topLeft,
                    child: Text(
                      widget.topic,
                      maxLines: _open ? null : _lines,
                      overflow: _open ? null : TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  if (long)
                    Text(
                      _open ? "Show less" : "Show more",
                      style: type(12.5, FontWeight.w600, cs.primary),
                    ),
                ],
              ),
            );
            if (!long) return body;
            return InkWell(
              onTap: () => setState(() => _open = !_open),
              child: body,
            );
          },
        ),
      ],
    );
  }
}

/// One whole Matrix ID in visible ASCII, so what is confirmed is what is
/// invited; the core checks it again.
final _matrixId = RegExp(r"^@[!-9;-~]+:[A-Za-z0-9.:\[\]-]+$");

/// Asks for the room's new name and renames it. The dialog stays open until
/// the server has taken the name, and says so when it has not.
Future<void> showRenameRoom(
  BuildContext context, {
  required RoomControl control,
  required String roomId,
  required String current,
}) => showLoomDialog<void>(
  context: context,
  builder: (_) => _EntryDialog(
    title: "Rename chat",
    label: "Name",
    initial: current,
    action: "Rename",
    note: "Everyone in the chat sees the new name.",
    failed: "Could not rename the chat. Try again.",
    check: (name) => name.isEmpty
        ? "Enter a name"
        : name.characters.length > 255
        ? "That name is too long"
        : null,
    submit: (name) async {
      if (name == current.trim()) return;
      await control.setRoomName(roomId: roomId, name: name);
    },
  ),
);

/// Asks for a Matrix ID, shows the whole of it for a yes, and invites that
/// account to the room. An invite to an [encrypted] room also hands over
/// what it takes to read it.
Future<void> showInviteToRoom(
  BuildContext context, {
  required RoomControl control,
  required String roomId,
  required bool encrypted,
}) => showLoomDialog<void>(
  context: context,
  builder: (_) => _EntryDialog(
    title: "Invite to chat",
    label: "Matrix ID",
    hint: "@name:example.org",
    initial: "",
    action: "Invite",
    note: "They get an invitation and join when they accept it.",
    failed: "Could not invite them. Check the ID and try again.",
    check: (id) =>
        _matrixId.hasMatch(id) ? null : "Enter an ID like @name:example.org",
    sure: (context, id) => context.confirm(
      title: "Invite this account?",
      action: "Invite",
      icon: Symbols.person_add_rounded,
      destructive: false,
      subject: Text(
        id,
        style: type(
          16,
          FontWeight.w600,
          Theme.of(context).colorScheme.onSurface,
        ),
      ),
      network: Network.matrix,
      note: encrypted
          ? "They are given the keys to read what is sent from now on, "
                "and earlier messages too if this chat shares its history."
          : "They can read what is sent from now on, and earlier messages "
                "too if this chat shares its history.",
    ),
    submit: (id) => control.inviteToRoom(roomId: roomId, userId: id),
  ),
);

/// Picks a photo, shows it for a yes, and sets it as the room's. Returns
/// what went wrong, to tell the user, or null when it was set or they
/// backed out.
Future<String?> changeRoomPhoto(
  BuildContext context, {
  required RoomControl control,
  required String roomId,
}) async {
  final (:Uint8List? bytes, :String? wrong) = await context.pickPhoto(
    note: "Everyone in the chat sees it.",
    network: Network.matrix,
  );
  if (bytes == null) return wrong;
  try {
    await control.setRoomAvatar(roomId: roomId, bytes: bytes);
    return null;
  } on Object {
    return "Could not change the photo.";
  }
}

/// One line of text and the action it is for. It closes once [submit] has
/// finished; a refusal stays on screen under the field.
class _EntryDialog extends StatefulWidget {
  const new({
    required this.title,
    required this.label,
    required this.initial,
    required this.action,
    required this.note,
    required this.failed,
    required this.check,
    required this.submit,
    this.hint,
    this.sure,
  });

  final String title;
  final String label;
  final String? hint;
  final String initial;
  final String action;
  final String note;

  /// Said when [submit] throws.
  final String failed;

  /// What is wrong with the trimmed text, or null.
  final String? Function(String text) check;

  /// Asked before [submit], when it takes a second yes. A no leaves the
  /// dialog as it was.
  final Future<bool> Function(BuildContext context, String text)? sure;
  final Future<void> Function(String text) submit;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(StringProperty("label", label))
      ..add(StringProperty("hint", hint))
      ..add(StringProperty("initial", initial))
      ..add(StringProperty("action", action))
      ..add(StringProperty("note", note))
      ..add(StringProperty("failed", failed))
      ..add(ObjectFlagProperty<Object>.has("check", check))
      ..add(ObjectFlagProperty<Object>.has("sure", sure))
      ..add(ObjectFlagProperty<Object>.has("submit", submit));
  }
}

class _EntryDialogState extends State<_EntryDialog> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final String text = _text.text.trim();
    final String? wrong = widget.check(text);
    if (wrong != null) {
      setState(() => _error = wrong);
      return;
    }
    if (widget.sure case final sure?) {
      if (!await sure(context, text) || !mounted) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.submit(text);
      if (mounted) Navigator.pop(context);
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = widget.failed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LoomDialogHeader(title: widget.title),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _text,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_submit()),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  labelText: widget.label,
                  hintText: widget.hint,
                  errorText: _error,
                  errorMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                widget.note,
                style: type(13, FontWeight.w400, cs.onSurfaceVariant),
              ),
              const SizedBox(height: 18),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton(
                  // Stays as it is while the change is sent: a second tap
                  // does nothing, and the label keeps the button's width.
                  onPressed: () => unawaited(_submit()),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Opacity(
                        opacity: _busy ? 0 : 1,
                        child: Text(widget.action),
                      ),
                      if (_busy)
                        SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: cs.onPrimary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
