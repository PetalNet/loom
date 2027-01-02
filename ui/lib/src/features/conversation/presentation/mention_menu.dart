import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../shared/shown_id.dart";
import "../../composer/presentation/mentions.dart";
import "../../people/application/address_book.dart";
import "../../people/domain/app_profile.dart";
import "../../people/presentation/account_agent_badge.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "sender_face.dart";

/// The @ picker: an M3 menu surface with a row per person (face, short
/// name, handle) and the highlighted row tinted. The whole room, where it
/// can be called on, is a last row that says what picking it does (#239).
/// Contacts show as themselves, but [onPick] gets the room's own profile:
/// its name is what the room is sent.
class MentionMenu extends ConsumerWidget {
  const new({
    super.key,
    required this.people,
    required this.highlight,
    required this.onPick,
  });
  final List<Typer> people;
  final int highlight;
  final ValueChanged<Typer> onPick;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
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
                        if (p.userId == roomMention)
                          SizedBox.square(
                            dimension: 28,
                            child: Icon(
                              Symbols.campaign_rounded,
                              size: 22,
                              color: s.onSurfaceVariant,
                            ),
                          )
                        else
                          AccountAgentBadged(
                            userId: p.userId,
                            size: 28,
                            child: SenderFace(
                              userId: p.userId,
                              name: p.name,
                              avatar: p.avatar,
                              size: 28,
                            ),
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
                            p.userId == roomMention
                                ? "Notify everyone"
                                : shownId(p.userId),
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
      ..add(IterableProperty<Typer>("people", people))
      ..add(IntProperty("highlight", highlight))
      ..add(ObjectFlagProperty<ValueChanged<Typer>>.has("onPick", onPick));
  }
}
