import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../composer/presentation/mentions.dart";
import "../../people/application/address_book.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";
import "sender_face.dart";

/// A picked mention in the composer: an M3 input chip, face and short name,
/// that the caret steps over and backspace deletes whole.
class MentionPill extends StatelessWidget {
  const new({super.key, required this.session, required this.mention});
  final LoomSession session;
  final Mention mention;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Container(
      height: 24,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsetsDirectional.fromSTEB(2, 2, 8, 2),
      decoration: BoxDecoration(
        color: s.secondaryContainer,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          SenderFace(
            session: session,
            name: mention.label,
            avatar: mention.avatar,
            size: 20,
          ),
          Text(
            mention.label,
            style: type(14, FontWeight.w500, s.onSecondaryContainer),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Mention>("mention", mention));
  }
}

/// The @ picker: an M3 menu surface with a row per person (face, short
/// name, handle) and the highlighted row tinted.
/// The picker for a mention being typed. Contacts show as themselves, but
/// [onPick] gets the room's own profile: its name is what the room is sent.
class MentionMenu extends ConsumerWidget {
  const new({
    super.key,
    required this.session,
    required this.people,
    required this.highlight,
    required this.onPick,
  });
  final LoomSession session;
  final List<Typer> people;
  final int highlight;
  final ValueChanged<Typer> onPick;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final Profiles profiles = ref.watch(profilesProvider(session));
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
      child: Material(
        color: s.surfaceContainer,
        elevation: 3,
        shadowColor: Colors.black,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, (p, raw)) in [
                for (final t in people) (profiles.typer(t), t),
              ].indexed)
                InkWell(
                  onTap: () => onPick(raw),
                  child: Container(
                    height: 48,
                    color: i == highlight
                        ? s.onSurface.withValues(alpha: .1)
                        : null,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      spacing: 12,
                      children: [
                        SenderFace(
                          session: session,
                          name: p.name,
                          avatar: p.avatar,
                          size: 28,
                        ),
                        Flexible(
                          child: Text(
                            mentionLabel(p.name, p.userId),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(14, FontWeight.w500, s.onSurface),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            p.userId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(12, FontWeight.w400, c.muted),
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
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<Typer>("people", people))
      ..add(IntProperty("highlight", highlight))
      ..add(ObjectFlagProperty<ValueChanged<Typer>>.has("onPick", onPick));
  }
}
