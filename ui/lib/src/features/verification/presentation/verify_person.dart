// Verifying someone else from their contact page (#257): one card that says
// whether they are verified and, when they are not, starts the emoji compare
// in the shared verification dialog.
import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "verify_sheet.dart";

/// Shown only when it can say or do something: the person is verified, or
/// they have keys and this device can verify them. Opens and closes with
/// the content below it, so nothing jumps when the answer arrives.
class VerifyPersonCard extends HookConsumerWidget {
  const new({required this.person, super.key});

  /// Null when the contact has no direct Matrix chat.
  final VerifyPerson? person;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(c).colorScheme;
    final DeviceVerification? v = session.verification;
    final String? user = person?.userId;
    final Future<UserTrust>? first = useMemoized(
      () => v == null || user == null ? null : v.trustOf(userId: user),
      [v, user],
    );
    // Asked again after a compare, and whenever anyone's identity changes, so
    // the page does not go on saying "Verified" under a lock that warns.
    final ValueNotifier<Future<UserTrust>?> again =
        useState<Future<UserTrust>?>(null);
    useEffect(() {
      final Object source = session;
      if (v == null || user == null || source is! RoomTrustSource) return null;
      final StreamSubscription<void> changes = source.trustChanges().listen(
        (_) => again.value = v.trustOf(userId: user),
        onError: (Object _) {},
      );
      return () => unawaited(changes.cancel());
    }, [v, user, session]);
    final UserTrust? trust = useFuture(again.value ?? first).data;
    final VerifyPerson? p = person;
    final bool show =
        v != null &&
        p != null &&
        trust != null &&
        (trust.verified || trust.canVerify);

    return AnimatedSwitcher(
      duration: c.motion,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, a) => SizeTransition(
        sizeFactor: a,
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: a, child: child),
      ),
      child: !show
          ? const SizedBox(key: ValueKey("none"), width: double.infinity)
          : Padding(
              key: const ValueKey("card"),
              padding: const EdgeInsets.only(top: 12),
              child: Material(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(22),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: trust.verified
                      ? null
                      : () async {
                          await c.showVerification(v, person: p);
                          if (c.mounted) {
                            again.value = v.trustOf(userId: p.userId);
                          }
                        },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 12,
                    ),
                    child: Row(
                      spacing: 12,
                      children: [
                        Icon(
                          trust.verified
                              ? Symbols.verified_user_rounded
                              : Symbols.shield_rounded,
                          size: 24,
                          color: trust.verified ? cs.primary : cs.onSurface,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Text(
                                trust.verified
                                    ? "Verified"
                                    : "Verify ${p.name}",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  14.5,
                                  FontWeight.w500,
                                  cs.onSurface,
                                ),
                              ),
                              Text(
                                trust.verified
                                    ? "You compared emoji with ${p.name}"
                                    : "Compare emoji to be sure it's really "
                                          "them",
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  12,
                                  FontWeight.w400,
                                  cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!trust.verified)
                          Icon(
                            Symbols.chevron_right_rounded,
                            size: 19,
                            color: cs.onSurfaceVariant,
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
    properties.add(DiagnosticsProperty<VerifyPerson?>("person", person));
  }
}
