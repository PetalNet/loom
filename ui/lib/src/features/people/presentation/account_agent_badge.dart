import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/agent_badge.dart";
import "../../session/application/account.dart";
import "../application/address_book.dart";

/// [AgentBadged] for the face of the account [userId], where a list or a chat
/// shows people by their accounts and not as contacts.
class AccountAgentBadged extends ConsumerWidget {
  const new({
    required this.userId,
    required this.size,
    required this.child,
    super.key,
  });
  final String userId;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext c, WidgetRef ref) => AgentBadged(
    agent: ref.watch(
      addressBookProvider(ref.watch(currentSessionProvider))
          .select((b) => b.isAgentUser(userId)),
    ),
    size: size,
    child: child,
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("userId", userId))
      ..add(DoubleProperty("size", size));
  }
}
