// The Matrix room items of a chat's details page (#244): whether it is
// encrypted, its topic, and renaming it, changing its topic or photo, turning
// on encryption and inviting someone. The page itself is the contact profile.
import "dart:async";
import "dart:convert" show utf8;
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IntProperty,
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
import "../../../shared/untrusted_text.dart";
import "../../conversation/application/room_details.dart";
import "../../conversation/domain/chat_trust.dart";
import "../../conversation/presentation/trust_lock.dart";
import "../../inbox/data/room_list.dart" show roomsFromCacheProvider;
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/address_book.dart";
import "../application/new_chat.dart";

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
///
/// Whoever has the power also changes both here, in a room on Matrix itself:
/// the topic, and encryption where it is not on yet. Anyone else only reads.
class RoomAboutCard extends HookConsumerWidget {
  const new({
    required this.roomId,
    required this.encryption,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final String roomId;
  final bool encryption;

  /// Around the card, and gone with it.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final ProviderListenable<RoomSummary?> row = roomMapProvider(session)
        .select((rooms) => rooms.value?[roomId]);
    final bool known = encryption && ref.watch(row) != null;
    final ChatTrust? trust = encryption
        ? watchChatTrust(
            ref,
            ref.watch(row),
            cached: ref.watch(roomsFromCacheProvider(session)),
          )
        : null;
    final RoomDetails? details = ref
        .watch(roomDetailsProvider((session, roomId)))
        .value;
    final String? topic = details?.topic;
    final Object live = session;
    final RoomControl? control = encryption && live is RoomControl
        ? live
        : null;
    final RoomSummary? room = encryption ? ref.watch(row) : null;
    final bool canSetTopic =
        control != null && room != null && (details?.canSetTopic ?? false);
    // A chat between two people is not asked for a topic it doesn't have.
    final bool canAddTopic = canSetTopic && topic == null && !room.isDirect;
    final bool canEncrypt =
        control != null &&
        room != null &&
        !room.encrypted &&
        (details?.canEncrypt ?? false);
    final String? bridgeBot = control != null && room != null && !room.encrypted
        ? details?.bridgeBot
        : null;
    void editTopic() {
      if (control == null) return;
      unawaited(
        showEditTopic(
          context,
          control: control,
          roomId: roomId,
          current: details?.topicText ?? "",
        ),
      );
    }

    // What each part showed stays drawn while it folds away, except that
    // nothing is claimed any more for a room that is gone.
    final ObjectRef<String?> keptTopic = useRef<String?>(null);
    if (topic != null) keptTopic.value = topic;
    final ObjectRef<String> keptBot = useRef("");
    if (bridgeBot != null) keptBot.value = bridgeBot;
    final ObjectRef<bool> drawn = useRef(false);
    if (known) drawn.value = true;
    final ChatTrust? lock = drawn.value ? trust : null;
    return Unfold(
      open: known || topic != null || canAddTopic,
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
                open: canEncrypt,
                child: _TurnOnEncryption(
                  onConfirmed: () async =>
                      await control?.enableEncryption(roomId: roomId),
                ),
              ),
              Unfold(
                open: bridgeBot != null,
                child: Padding(
                  // In line with the words above it.
                  padding: const EdgeInsetsDirectional.fromSTEB(68, 0, 16, 14),
                  child: Text(
                    "Encryption isn't offered: ${keptBot.value} looks like a bridge's bot",
                    style: type(13, FontWeight.w400, cs.onSurfaceVariant),
                  ),
                ),
              ),
              Unfold(
                open: topic != null,
                child: _Topic(
                  keptTopic.value ?? "",
                  divided: lock != null,
                  onEdit: canSetTopic ? editTopic : null,
                ),
              ),
              // Trades places with the topic, on the same frames.
              Unfold(
                open: canAddTopic,
                child: _AddTopic(divided: lock != null, onTap: editTopic),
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

/// Turns on the room's encryption, after a yes that says there is no way
/// back. Nothing here claims the room is encrypted: the row above does once
/// the room does, and this folds away on the same frames.
class _TurnOnEncryption extends HookWidget {
  const new({required this.onConfirmed});
  final Future<void> Function() onConfirmed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    // From the yes until the room says it is encrypted.
    final ValueNotifier<bool> sending = useState(false);
    final ValueNotifier<bool> failed = useState(false);
    Future<void> turnOn() async {
      if (sending.value) return;
      final bool sure = await context.confirm(
        title: "Turn on encryption?",
        action: "Turn on",
        icon: Symbols.lock_rounded,
        network: Network.matrix,
        note:
            "This can't be undone. Messages sent from now on are end-to-end "
            "encrypted, and earlier ones stay as they are. A bot, or a "
            "bridge to another network, that can't read encrypted messages "
            "stops working in this chat for good.",
        destructive: false,
      );
      if (!sure || !context.mounted || sending.value) return;
      sending.value = true;
      failed.value = false;
      try {
        await onConfirmed();
      } on Object {
        if (!context.mounted) return;
        sending.value = false;
        failed.value = true;
      }
    }

    return Padding(
      // In line with the words above it.
      padding: const EdgeInsetsDirectional.fromSTEB(68, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FilledButton.tonalIcon(
            // Stays as it is while it is sent: a second tap does nothing.
            onPressed: () => unawaited(turnOn()),
            icon: SizedBox.square(
              dimension: 18,
              child: sending.value
                  ? CircularProgressIndicator(
                      strokeWidth: 2,
                      color: cs.onSecondaryContainer,
                    )
                  : const Icon(Symbols.lock_rounded, size: 18),
            ),
            label: const Text("Turn on encryption"),
          ),
          Unfold(
            open: failed.value,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                "Encryption was not turned on. Try again.",
                style: type(13, FontWeight.w400, cs.error),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ObjectFlagProperty<Object>.has("onConfirmed", onConfirmed));
  }
}

/// The line that sets the topic off from the encryption row above it.
class _TopicDivider extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    indent: 16,
    endIndent: 16,
    color: Theme.of(context).colorScheme.outlineVariant,
  );
}

/// Where the topic would be, for whoever may give the room one.
class _AddTopic extends StatelessWidget {
  const new({required this.divided, required this.onTap});
  final bool divided;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (divided) const _TopicDivider(),
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              spacing: 10,
              children: [
                Icon(Symbols.edit_rounded, size: 20, color: cs.primary),
                Expanded(
                  child: Text(
                    "Add a topic",
                    style: type(14, FontWeight.w600, cs.primary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("divided", value: divided, ifTrue: "divided"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

/// A topic, cut to a few lines until it is tapped.
class _Topic extends StatefulWidget {
  const new(this.topic, {required this.divided, required this.onEdit});
  final String topic;

  /// Changes the topic; null for someone who may only read it.
  final VoidCallback? onEdit;

  /// Whether a line above it sets it off from the encryption row.
  final bool divided;

  @override
  State<_Topic> createState() => _TopicState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("topic", topic))
      ..add(FlagProperty("divided", value: divided, ifTrue: "divided"))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onEdit", onEdit));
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
    final VoidCallback? onEdit = widget.onEdit;
    final double end = onEdit == null ? 16 : 4;
    final words = LayoutBuilder(
      builder: (context, box) {
        final measure = TextPainter(
          text: TextSpan(text: widget.topic, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: _lines,
        )..layout(maxWidth: box.maxWidth - 16 - end);
        final bool long = measure.didExceedMaxLines;
        measure.dispose();
        final body = Padding(
          padding: EdgeInsetsDirectional.fromSTEB(16, 12, end, 14),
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
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.divided) const _TopicDivider(),
        if (onEdit == null)
          words
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: words),
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 2, end: 6),
                child: IconButton(
                  tooltip: "Edit topic",
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Symbols.edit_rounded, size: 20),
                  onPressed: onEdit,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// The longest topic that is sent, in bytes; the core refuses a longer one.
const int _topicMax = 16 * 1024;

/// Asks for the room's topic, starting from [current], and sets it; an empty
/// one takes the topic away. The dialog stays open until the server has
/// taken it, and says so when it has not.
Future<void> showEditTopic(
  BuildContext context, {
  required RoomControl control,
  required String roomId,
  required String current,
}) {
  // What the topic is being typed over.
  var was = current;
  return showLoomDialog<void>(
    context: context,
    builder: (_) => _EntryDialog(
      title: current.isEmpty ? "Add a topic" : "Edit topic",
      label: "Topic",
      initial: current,
      lines: 6,
      action: "Save",
      note: current.isEmpty
          ? "Everyone in the chat sees it."
          : "Everyone in the chat sees it. Leave it empty to remove it.",
      failed: "Could not change the topic. Try again.",
      check: (topic) => utf8.encode(topic).length > _topicMax
          ? "That topic is too long"
          : null,
      submit: (topic) async {
        final String? now = await control.setRoomTopic(
          roomId: roomId,
          topic: topic,
          was: was,
        );
        if (now == null) return null;
        was = now;
        return _changedMeanwhile(now, "Save");
      },
    ),
  );
}

/// What to say when someone else changed a text to [now] while it was being
/// edited here: [action] once more replaces that.
String _changedMeanwhile(String now, String action) {
  final String shown = plainName(now, max: 120);
  return shown.isEmpty
      ? "Someone just removed it. $action again to use yours."
      : "Someone just changed it to “$shown”. $action again to replace that.";
}

/// Unlike a room state change this never calls a network's rename API.
Future<void> showPrivateChatName(
  BuildContext context,
  AddressBook book,
  Contact chat,
) => showLoomDialog<void>(
  context: context,
  constraints: const BoxConstraints(maxWidth: 440),
  builder: (_) => _EntryDialog(
    title: "Rename for me",
    label: "Chat name",
    initial: book.chatAlias(chat.id) ?? book.originalName(chat),
    action: "Save",
    note: "Only you see this name in Loom and notifications. Clear it to restore the original name.",
    failed: "Couldn’t save the name. Try again.",
    check: (name) =>
        name.characters.length > 255 ? "That name is too long" : null,
    submit: (name) async {
      await book.renameForMe(chat.id, name);
      return null;
    },
  ),
);

/// Asks for the room's new name and renames it. The dialog stays open until
/// the server has taken the name, and says so when it has not.
Future<void> showRenameRoom(
  BuildContext context, {
  required RoomControl control,
  required String roomId,
  required String current,
}) {
  // What the name is being typed over.
  var was = current;
  return showLoomDialog<void>(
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
        final String? now = await control.setRoomName(
          roomId: roomId,
          name: name,
          was: was,
        );
        if (now == null) return null;
        was = now;
        return _changedMeanwhile(now, "Rename");
      },
    ),
  );
}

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
        matrixId(id) == id ? null : "Enter an ID like @name:example.org",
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
    submit: (id) async {
      await control.inviteToRoom(roomId: roomId, userId: id);
      return null;
    },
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

/// One line of text, or a few, and the action it is for. It closes once [submit] has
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
    this.lines = 1,
  });

  final String title;
  final String label;
  final String? hint;
  final String initial;
  final String action;
  final String note;

  /// How many lines the field grows to. With more than one, Enter starts a
  /// new line and only the button submits.
  final int lines;

  /// Said when [submit] throws.
  final String failed;

  /// What is wrong with the trimmed text, or null.
  final String? Function(String text) check;

  /// Asked before [submit], when it takes a second yes. A no leaves the
  /// dialog as it was.
  final Future<bool> Function(BuildContext context, String text)? sure;

  /// Does it. What it returns is said under the field, which stays as it was
  /// typed; null is done.
  final Future<String?> Function(String text) submit;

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
      ..add(IntProperty("lines", lines))
      ..add(StringProperty("failed", failed))
      ..add(ObjectFlagProperty<Object>.has("check", check))
      ..add(ObjectFlagProperty<Object>.has("sure", sure))
      ..add(ObjectFlagProperty<Object>.has("submit", submit));
  }
}

class _EntryDialogState extends State<_EntryDialog> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      // A name is mostly replaced, a longer text mostly added to.
      baseOffset: widget.lines == 1 ? 0 : widget.initial.length,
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
      final String? note = await widget.submit(text);
      if (!mounted) return;
      if (note == null) return Navigator.pop(context);
      setState(() {
        _busy = false;
        _error = note;
      });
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
    final bool several = widget.lines > 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LoomDialogHeader(title: widget.title),
        // Over a keyboard on a small phone there is not room for all of it.
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _text,
                  autofocus: true,
                  autocorrect: several,
                  minLines: several ? 3 : null,
                  maxLines: widget.lines,
                  keyboardType: several ? TextInputType.multiline : null,
                  textCapitalization: several
                      ? TextCapitalization.sentences
                      : TextCapitalization.none,
                  textInputAction: several
                      ? TextInputAction.newline
                      : TextInputAction.done,
                  onSubmitted: several ? null : (_) => unawaited(_submit()),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: widget.label,
                    hintText: widget.hint,
                    errorText: _error,
                    errorMaxLines: 6,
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
        ),
      ],
    );
  }
}
