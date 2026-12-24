import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/empty_state.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/shown_id.dart";
import "../../people/application/address_book.dart";
import "../../people/application/ignored.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";

/// Settings › Privacy › Ignored people (#252): everyone on the
/// account's Matrix ignore list, each with a way off it.
class IgnoredPeople extends ConsumerStatefulWidget {
  const new({required this.session, super.key});
  final LoomSession session;

  @override
  ConsumerState<IgnoredPeople> createState() => _IgnoredPeopleState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LoomSession>("session", session));
  }
}

class _IgnoredPeopleState extends ConsumerState<IgnoredPeople> {
  /// Who a change is being sent for, and who the last one failed for.
  final _busy = <String>{};
  String? _failed;

  Future<void> _stop(String user) async {
    setState(() {
      _busy.add(user);
      _failed = null;
    });
    try {
      await widget.session.setIgnored(userId: user, on: false);
    } on Object {
      if (mounted) setState(() => _failed = user);
    } finally {
      if (mounted) setState(() => _busy.remove(user));
    }
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final TextTheme text = Theme.of(c).textTheme;
    final AsyncValue<IList<String>> list = ref.watch(
      ignoredUsersProvider(widget.session),
    );
    final Profiles profiles = ref.watch(profilesProvider(widget.session));
    return Scaffold(
      appBar: AppBar(title: const Text("Ignored people")),
      body: SafeArea(
        child: switch (list) {
          AsyncData(:final value) when value.isEmpty => const EmptyState(
            Symbols.block_rounded,
            "No one is ignored",
            "To ignore someone on Matrix, hold one of their messages and "
                "choose Ignore this person.",
          ),
          AsyncData(:final value) => ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              SettingsGroup(null, [
                for (final user in value)
                  Padding(
                    key: ValueKey(user),
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      10,
                      8,
                      10,
                    ),
                    child: Row(
                      spacing: 12,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                profiles[user]?.name ?? shownId(user),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyLarge?.copyWith(
                                  color: s.onSurface,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              if (_failed == user)
                                Text(
                                  "Still ignored. Check your connection.",
                                  style: text.bodyMedium?.copyWith(
                                    color: s.error,
                                  ),
                                )
                              else if (profiles[user] != null)
                                Text(
                                  shownId(user),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodyMedium?.copyWith(
                                    color: s.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: _busy.contains(user)
                              ? null
                              : () => _stop(user),
                          child: const Text("Stop ignoring"),
                        ),
                      ],
                    ),
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 14, 32, 0),
                child: Text(
                  "Their messages are hidden in every Matrix chat. The list "
                  "is kept on your Matrix account, so it applies on all "
                  "your devices.",
                  style: text.bodyMedium?.copyWith(color: s.onSurfaceVariant),
                ),
              ),
            ],
          ),
          AsyncError() => const EmptyState(
            Symbols.cloud_off_rounded,
            "Could not load the list",
            "Check your connection and open this page again.",
          ),
          _ => const SizedBox.shrink(),
        },
      ),
    );
  }
}
