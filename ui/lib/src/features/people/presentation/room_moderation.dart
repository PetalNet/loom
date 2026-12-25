import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, ObjectFlagProperty, StringProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";

/// Something a moderator does to one person in a Matrix room (#245).
enum ModerationKind { role, kick, ban, unban, accept, decline }

/// One moderation choice; `role` is the role a [ModerationKind.role] gives.
typedef Moderation = ({ModerationKind kind, String? role});

/// A row for a person's menu.
typedef ModerationItem = ({
  IconData icon,
  String label,
  Moderation action,
  bool danger,
});

/// A display name as a question can hold it: [plainName], at most 40
/// characters. A name is whatever its owner typed, so it is never the only
/// thing that says who a question is about: the Matrix ID is shown under
/// it, on a line of its own.
String askedName(String name) => switch (plainName(name, max: 40)) {
  "" => "this person",
  final String shown => shown,
};

/// What this account may do to [person], from the room's power levels: a
/// row for each, and nothing it lacks the power for. Its own row offers
/// only stepping down.
List<ModerationItem> moderationItems(RoomPerson person) => [
  for (final role in person.roles)
    (
      icon: switch (role) {
        "admin" => Symbols.shield_person_rounded,
        "moderator" => Symbols.add_moderator_rounded,
        _ => Symbols.remove_moderator_rounded,
      },
      label: switch (role) {
        _ when person.me => "Step down to $role",
        "admin" => "Make admin",
        "moderator" => "Make moderator",
        _ => "Make member",
      },
      action: (kind: ModerationKind.role, role: role),
      danger: person.me,
    ),
  if (person.canKick)
    (
      icon: Symbols.person_remove_rounded,
      label: person.membership == "invite" ? "Cancel invite" : "Remove",
      action: (kind: ModerationKind.kick, role: null),
      danger: true,
    ),
  if (person.canBan)
    (
      icon: Symbols.gavel_rounded,
      label: "Ban",
      action: (kind: ModerationKind.ban, role: null),
      danger: true,
    ),
  if (person.canUnban)
    (
      icon: Symbols.undo_rounded,
      label: "Lift ban",
      action: (kind: ModerationKind.unban, role: null),
      danger: false,
    ),
];

/// What to say on the person's row when [action] could not be done.
String moderationFailure(Moderation action) => switch (action.kind) {
  ModerationKind.role => "Role not changed. Check your connection.",
  ModerationKind.kick => "Not removed. Check your connection.",
  ModerationKind.ban => "Not banned. Check your connection.",
  ModerationKind.unban => "Still banned. Check your connection.",
  ModerationKind.accept => "Not let in. Check your connection.",
  ModerationKind.decline => "Not declined. Check your connection.",
};

/// Said of a request to join that was taken back, or answered elsewhere,
/// before this answer to it: nothing was sent.
const _over = "No longer asking";

/// Asks, naming the person's full Matrix ID (the membership's own, never
/// only a name), then does [action] to [person]. Returns what to say on
/// their row, or null when cancelled. The core checks the room's power
/// levels again when it is asked, whatever this screen was built from.
/// [onSend] is called after the yes, as the change is sent. Throws when the
/// room or the server refuses.
Future<String?> moderate(
  BuildContext context, {
  required RoomModerator moderator,
  required String room,
  required RoomPerson person,
  required String name,
  required Moderation action,
  VoidCallback? onSend,
}) async {
  final String id = person.userId;
  final String shown = askedName(name);
  // The dialog outlives this call by its closing animation, so it keeps the
  // field and only hands the text back.
  var why = "";
  final bool asksWhy =
      action.kind == ModerationKind.kick ||
      action.kind == ModerationKind.ban ||
      action.kind == ModerationKind.decline;
  final (
    String title,
    String button,
    IconData icon,
    String note,
    bool destructive,
  ) = switch (action) {
    // Giving up this account's own role: nobody below can give it back.
    (kind: ModerationKind.role, :final role) when person.me => (
      "Step down to $role?",
      "Step down",
      Symbols.remove_moderator_rounded,
      person.onlyAdmin
          ? "No one else in this room has your role or a higher one. If "
                "you step down, nobody, including you, can give it back, "
                "change the room's settings it allows or give anyone a "
                "role. This can't be undone."
          : "You can't undo this yourself: only someone who keeps your "
                "current role, or a higher one, can give it back.",
      true,
    ),
    (kind: ModerationKind.kick, role: _) => (
      person.membership == "invite"
          ? "Cancel $shown's invite?"
          : "Remove $shown?",
      "Remove",
      Symbols.person_remove_rounded,
      "They leave this room now. They can come back if the room lets "
          "them, or if someone invites them.",
      true,
    ),
    (kind: ModerationKind.ban, role: _) => (
      "Ban $shown?",
      "Ban",
      Symbols.gavel_rounded,
      "They leave this room now and can't come back until the ban is "
          "lifted.",
      true,
    ),
    (kind: ModerationKind.unban, role: _) => (
      "Lift $shown's ban?",
      "Lift ban",
      Symbols.undo_rounded,
      "They are not brought back, but can join or be invited again.",
      false,
    ),
    (kind: ModerationKind.accept, role: _) => (
      "Let $shown in?",
      "Let in",
      Symbols.person_add_rounded,
      "They are invited, and can read what is sent from now on. If this "
          "room shares its history, they can read earlier messages too.",
      false,
    ),
    (kind: ModerationKind.decline, role: _) => (
      "Decline $shown's request?",
      "Decline",
      Symbols.person_off_rounded,
      "They don't join. They can ask again while this room lets people "
          "ask.",
      true,
    ),
    (kind: ModerationKind.role, role: "admin") => (
      "Make $shown an admin?",
      "Make admin",
      Symbols.shield_person_rounded,
      "An admin can change this room's settings and everyone's roles. "
          "Once they are one you can't demote, remove or ban them, "
          "unless you are the room's owner.",
      true,
    ),
    (kind: ModerationKind.role, role: "moderator") => (
      "Make $shown a moderator?",
      "Change",
      Symbols.add_moderator_rounded,
      "A moderator can remove and ban people and delete their messages, "
          "where this room allows it.",
      false,
    ),
    (kind: ModerationKind.role, role: _) => (
      "Make $shown a member?",
      "Change",
      Symbols.remove_moderator_rounded,
      "They lose the role they have in this room.",
      true,
    ),
  };
  final bool ok = await context.confirm(
    title: title,
    action: button,
    icon: icon,
    subject: _Who(id: id, onReason: asksWhy ? (text) => why = text : null),
    network: Network.matrix,
    note: note,
    destructive: destructive,
  );
  if (!ok) return null;
  onSend?.call();
  why = why.trim();
  switch (action.kind) {
    case ModerationKind.kick:
      await moderator.kick(
        roomId: room,
        userId: id,
        reason: why.isEmpty ? null : why,
      );
      return person.membership == "invite" ? "Invite cancelled" : "Removed";
    case ModerationKind.ban:
      await moderator.ban(
        roomId: room,
        userId: id,
        reason: why.isEmpty ? null : why,
      );
      return "Banned";
    case ModerationKind.accept:
      return await moderator.acceptKnock(roomId: room, userId: id)
          ? "Invited"
          : _over;
    case ModerationKind.decline:
      return await moderator.declineKnock(
            roomId: room,
            userId: id,
            reason: why.isEmpty ? null : why,
          )
          ? "Declined"
          : _over;
    case ModerationKind.unban:
      await moderator.unban(roomId: room, userId: id);
      return "Ban lifted";
    case ModerationKind.role:
      await moderator.setRole(roomId: room, userId: id, role: action.role!);
      return switch (action.role) {
        "admin" => "Now an admin",
        "moderator" => "Now a moderator",
        _ => "Now a member",
      };
  }
}

/// Who a confirmation is about: their full Matrix ID, which unlike a name
/// can't be someone else's, and for a removal a place to say why.
class _Who extends StatelessWidget {
  const new({required this.id, required this.onReason});
  final String id;
  final ValueChanged<String>? onReason;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        SelectableText(
          shownId(id),
          style: type(15, FontWeight.w500, s.onSurface),
        ),
        if (onReason != null)
          TextField(
            onChanged: onReason,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: "Reason (optional)",
              helperText: "Shown to them and to the room.",
              counterText: "",
            ),
          ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("id", id))
      ..add(
        ObjectFlagProperty<ValueChanged<String>?>.has("onReason", onReason),
      );
  }
}
