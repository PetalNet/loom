import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, ObjectFlagProperty;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/photo.dart";
import "../../../shared/shown_id.dart";
import "../../session/domain/session.dart";

/// One Matrix user in a list a chat is started from (New chat's search and
/// New group's picker): their photo, name and, always, their full Matrix
/// ID, since a display name is whatever its owner typed.
class MatrixPersonTile extends StatelessWidget {
  const new({
    required this.session,
    required this.person,
    required this.onTap,
    this.trailing,
    super.key,
  });
  final LoomSession session;
  final Typer person;
  final VoidCallback? onTap;
  final Widget? trailing;

  static const _size = 44.0;

  @override
  Widget build(BuildContext c) {
    final String id = shownId(person.userId);
    final bool named = person.name.trim().isNotEmpty && person.name != id;
    final String clean = (named ? person.name : id)
        .replaceFirst("@", "")
        .trim();
    final fallback = Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        color: nameHue(person.userId),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        clean.characters.firstOrNull?.toUpperCase() ?? "?",
        style: const TextStyle(
          fontFamily: textFamily,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: Color(0xff111318),
        ),
      ),
    );
    return ListTile(
      leading: SizedBox.square(
        dimension: _size,
        child: ClipOval(
          child: MatrixPhoto(
            session: session,
            source: person.avatar,
            size: _size,
            fallback: fallback,
          ),
        ),
      ),
      title: named
          ? Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis)
          : Text(id),
      // The ID is who this is, so all of it is shown: cut short, its end,
      // the server, is what would be lost.
      subtitle: named ? Text(id) : null,
      trailing: trailing,
      onTap: onTap,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Typer>("person", person))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap));
  }
}
