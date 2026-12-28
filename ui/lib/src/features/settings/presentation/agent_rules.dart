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
import "../../session/application/account.dart";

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

    return Scaffold(
      appBar: AppBar(title: const Text("Agents")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text(
                "Accounts that match a rule are agents: their chats move to "
                "the Agents tab. A rule is matched against the whole Matrix "
                "ID, never a name. * stands for any part of what comes before "
                "the colon; the server has to match exactly. A mark you set on "
                "a contact wins over every rule.",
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
            UnfoldSlot(
              child: rules.isEmpty
                  ? null
                  : SettingsGroup(null, [
                      for (final rule in rules)
                        Padding(
                          key: ValueKey(rule),
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            16,
                            6,
                            8,
                            6,
                          ),
                          child: Row(
                            spacing: 12,
                            children: [
                              Expanded(child: Text(rule)),
                              IconButton(
                                tooltip: "Remove $rule",
                                onPressed: () => book.removeAgentRule(rule),
                                icon: const Icon(Symbols.close_rounded),
                              ),
                            ],
                          ),
                        ),
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}
