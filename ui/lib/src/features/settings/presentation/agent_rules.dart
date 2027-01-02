import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/settings_rows.dart";
import "../../../components/unfold.dart";
import "../../people/application/address_book.dart";
import "../../people/domain/agents.dart";
import "../../people/presentation/agent_join.dart";
import "../../session/application/account.dart";
import "../application/control.dart";

/// Settings › Chats › Agents (#439): the MXID rules that make accounts
/// agents, kept in the encrypted contact book.
class AgentRules extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final AddressBook book = ref.watch(
      addressBookProvider(ref.watch(currentSessionProvider)),
    );
    final Control settings = ref.watch(
      controlProvider(ref.watch(currentSessionProvider)),
    );
    final IList<String> rules = book.agentRules;
    final TextEditingController field = useTextEditingController();
    final ValueNotifier<bool> wrong = useState(false);
    Future<void> add() async {
      final String rule = field.text.trim();
      if (rule.isEmpty) return;
      if (!validAgentRule(rule)) {
        wrong.value = true;
        return;
      }
      field.clear();
      await book.addAgentRule(rule);
    }

    Future<void> join(String rule, {required bool on}) async {
      if (on &&
          !await confirmJoins(
            c,
            who: whoMatches(rule),
            waiting: book.waitingFor((user) => matchesAgentRule(rule, user)),
            warning: broadRuleWarning(rule),
          )) {
        return;
      }
      await book.setRuleJoins(rule, on: on);
    }

    return Scaffold(
      appBar: AppBar(title: const Text("Agents")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            // As wide as the groups under it, in a wide window too.
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsGroup("Usage display", [
                      SettingsRow(
                        "Account limits",
                        trailing: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: false,
                              label: Text("Remaining"),
                            ),
                            ButtonSegment(value: true, label: Text("Used")),
                          ],
                          selected: {settings.value("usageUsed", false)},
                          onSelectionChanged: (values) => unawaited(
                            settings.set("usageUsed", values.single),
                          ),
                        ),
                      ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: Text(
                        "Chats with matching accounts move to the Agents tab. "
                        "Rules match Matrix IDs, not names; * stands for anything "
                        "before the colon. A mark on a contact wins.",
                        style: type(13, FontWeight.w400, cs.onSurfaceVariant),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 16, 16, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: field,
                              autocorrect: false,
                              enableSuggestions: false,
                              keyboardType: TextInputType.emailAddress,
                              onChanged: (_) => wrong.value = false,
                              onSubmitted: (_) => add(),
                              decoration: InputDecoration(
                                labelText: "Rule",
                                hintText: "@*-agent:example.org",
                                errorText: wrong.value
                                    ? "Use @name:server, with no * in the server"
                                    : null,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: IconButton.filledTonal(
                              tooltip: "Add rule",
                              onPressed: add,
                              icon: const Icon(Symbols.add_rounded),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (book.joinRules.isNotEmpty && !book.joinsSynced)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                        child: Text(
                          joinsUnsynced,
                          style: type(13, FontWeight.w400, cs.error),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            for (final rule in rules)
              UnfoldSlot(
                key: ValueKey(rule),
                child: SettingsGroup(null, [
                  SettingsRow(
                    rule,
                    detail: "Agents: ${whoMatches(rule)}",
                    trailing: IconButton(
                      tooltip: "Remove $rule",
                      onPressed: () => book.removeAgentRule(rule),
                      icon: const Icon(Symbols.close_rounded),
                    ),
                  ),
                  SettingsRow(
                    "Join their invites",
                    detail: book.ruleJoins(rule)
                        ? "Without asking, while Loom is open"
                        : "You answer each invite",
                    value: book.ruleJoins(rule),
                    onChanged: (on) => unawaited(join(rule, on: on)),
                  ),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}
