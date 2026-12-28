import "dart:async";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../session/application/account.dart";
import "../application/address_book.dart";

/// What joining does, said before it is switched on: whom it lets in, and
/// what is joined at once.
Future<bool> confirmJoins(
  BuildContext c, {
  required String who,
  required int waiting,
  String? warning,
}) => c.confirm(
  title: "Join their invites?",
  action: "Join",
  destructive: false,
  // A paragraph each: whom it lets in, the risk, and what stays out.
  note: [
    """
While Loom is open, it joins every chat $who invites you to, without asking. ${switch (waiting) {
      0 => "No invite is waiting from them now.",
      1 => "1 invite waiting now will be joined.",
      _ => "$waiting invites waiting now will be joined.",
    }}""",
    ?warning,
    "Chats you have left or declined are not joined.",
  ].join("\n\n"),
);

/// Why nothing is being joined on this device, when nothing is.
const joinsUnsynced =
    "Nothing is joined on this device until your contacts have synced to it.";

/// What a contact's switch says of the accounts a rule joins as it is.
String alreadyJoined(Set<String> rules, List<String> accounts) =>
    "Your rule ${rules.join(", ")} already joins ${accounts.join(", ")}";

/// On an agent's contact page: whether its invites are joined without a tap.
class AgentJoin extends ConsumerWidget {
  const new(this.accounts, {super.key});

  /// The agent's own Matrix accounts, each shown and granted by its full ID.
  final List<String> accounts;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IterableProperty<String>("accounts", accounts));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final AddressBook book = ref.watch(
      addressBookProvider(ref.watch(currentSessionProvider)),
    );
    final List<String> agents = accounts.where(book.isAgentUser).toList();
    if (agents.isEmpty) return const SizedBox.shrink();
    // A rule already lets these in, and is switched off where it was made.
    final Set<String> rules = {
      for (final user in agents) ?book.joiningRule(user),
    };
    final bool ruled = agents.every((u) => book.joiningRule(u) != null);
    final List<String> joined = agents.where(book.joinsFrom).toList();
    // On while any of them is joined by hand, so that it can be switched off.
    final bool on =
        ruled ||
        joined.length == agents.length ||
        joined.any(book.joinUsers.contains);
    final String from = agents.join(", ");
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      // The page has its own margins: the row's surface alone.
      child: SettingsSurface(
        above: 0,
        below: 0,
        child: SettingsRow(
          // With no switch to turn, it says what happens, not what to do.
          ruled ? "Invites are joined" : "Join their invites",
          detail: [
            if (ruled)
              "By your rule ${rules.join(", ")}"
            else if (on)
              "From ${joined.join(", ")}"
            else ...[
              "From $from",
              if (rules.isNotEmpty) alreadyJoined(rules, joined),
            ],
          ].join(". "),
          value: ruled ? null : on,
          onChanged: ruled
              ? null
              : (next) => unawaited(() async {
                  if (next &&
                      !await confirmJoins(
                        c,
                        who: from,
                        waiting: book.waitingFor(agents.contains),
                      )) {
                    return;
                  }
                  await book.setJoinsUsers(agents, on: next);
                }()),
        ),
      ),
    );
  }
}
