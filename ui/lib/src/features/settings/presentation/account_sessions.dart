import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, IterableProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/ago.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/open_page.dart";
import "../../../shared/shown_id.dart";
import "../../session/application/account.dart";
import "../application/account_service.dart";

/// Asks for one line of text. A [secret] is hidden while typed and returned
/// untrimmed. Null when cancelled or left empty.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = "",
  String action = "Save",
  bool secret = false,
}) {
  var value = initial;
  void done(BuildContext c) {
    if (value.trim().isNotEmpty) {
      Navigator.pop(c, secret ? value : value.trim());
    }
  }

  return showDialog<String>(
    context: context,
    // It holds a field to fill in.
    // ignore: loom_lints/shared_confirm
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: TextFormField(
          initialValue: initial,
          autofocus: true,
          obscureText: secret,
          enableSuggestions: !secret,
          autocorrect: !secret,
          decoration: InputDecoration(labelText: label),
          onChanged: (v) => value = v,
          onFieldSubmitted: (_) => done(c),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text("Cancel"),
        ),
        FilledButton(onPressed: () => done(c), child: Text(action)),
      ],
    ),
  );
}

/// The devices signed in to the account, one short row each. Tapping a row
/// offers to rename it or, for another device, sign it out.
class AccountSessions extends ConsumerStatefulWidget {
  const new({required this.service, this.initial, super.key});
  final AccountService service;

  /// What the account page already loaded, shown until this page's own
  /// refresh answers.
  final List<AccountRow>? initial;

  @override
  ConsumerState<AccountSessions> createState() => _Sessions();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<AccountService>("service", service))
      ..add(IterableProperty<AccountRow>("initial", initial));
  }
}

class _Sessions extends ConsumerState<AccountSessions> {
  late List<AccountRow>? _devices = widget.initial;
  bool _failed = false;
  bool _busy = false;
  int _loading = 0;
  String? _info;

  /// The person was sent to their server's account page, and what they did
  /// there shows once they are back.
  bool _away = false;
  late final AppLifecycleListener _back;

  /// Where the server signs the other devices out, by ID, as far as it has
  /// said: null for one it names no page for.
  Map<String, String?> _pages = const {};
  bool _pagesFailed = false;
  Future<void>? _asking;

  /// The server of the first page the person was offered here.
  String? _firstHost;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(
      onResume: () {
        if (!_away) return;
        _away = false;
        unawaited(_reload());
      },
    );
    unawaited(_run(() async {}));
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  /// Counts the requests in flight, which is when the progress bar shows.
  /// Waiting on a dialog is not work.
  Future<T> _work<T>(Future<T> Function() request) async {
    _loading++;
    if (mounted) setState(() {});
    try {
      return await request();
    } finally {
      _loading--;
      if (mounted) setState(() {});
    }
  }

  Future<void> _reload() async {
    try {
      _devices = await _work(widget.service.devices);
      _failed = false;
      // The list is of use without them.
      unawaited(_askPages());
    } on Object {
      _failed = true;
    }
  }

  bool _isElsewhere(AccountRow row) => row["elsewhere"] == true;

  /// Asks where the server signs the other devices out, on an account that
  /// can't do it here.
  Future<void> _askPages() =>
      _asking ??= _fetchPages().whenComplete(() => _asking = null);

  Future<void> _fetchPages() async {
    final List<String> ids = [
      for (final d in _devices ?? const <AccountRow>[])
        if (_isElsewhere(d)) d["id"]! as String,
    ];
    if (ids.isEmpty) return;
    try {
      _pages = await _work(() => widget.service.devicePages(ids));
      _pagesFailed = false;
    } on Object {
      _pagesFailed = true;
    }
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      await change();
      await _reload();
    } on Object {
      _info = "Couldn’t confirm the change. Try again.";
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _name(AccountRow row) => row["name"] as String? ?? "Unnamed device";

  Future<void> _rename(AccountRow row) => _run(() async {
    final String current = row["name"] as String? ?? "";
    final String? value = await askText(
      context,
      title: "Rename device",
      label: "Name",
      initial: current,
    );
    if (value == null || value == current) return;
    await _work(() => widget.service.renameDevice(row["id"]! as String, value));
  });

  /// Offers to open the server's own [page] and does. False when the person
  /// would not, or nothing could open it.
  Future<bool> _visit(String page, String title, String why) async {
    final String first = _firstHost ??= shownHost(page);
    final moved = shownHost(page) != first;
    final String opens = opensPage(page, before: first);
    if (!await context.confirm(
      title: moved ? "The page has moved" : title,
      action: "Open page",
      icon: Symbols.open_in_new_rounded,
      note: moved ? "$title $opens" : "$why $opens.",
      destructive: false,
    )) {
      return false;
    }
    final bool opened = await openPage(page);
    if (!opened) _info = "Couldn’t open the browser. Try again.";
    return opened;
  }

  Future<void> _revoke(AccountRow row) => _run(() async {
    final id = row["id"]! as String;
    if (_isElsewhere(row)) {
      if (!_pages.containsKey(id)) await _askPages();
      if (!mounted) return;
      final String? page = _pages[id];
      if (page == null) {
        _info = _pages.containsKey(id)
            ? "Your server has no page to sign this device out on."
            : "Couldn’t ask your server where to sign this device out. Try again.";
        return;
      }
      _away = await _visit(
        page,
        "Sign out ${_name(row)}?",
        "Your server signs devices out on its own page.",
      );
      return;
    }
    final String user = ref.read(currentSessionProvider).userId();
    if (row["current"] != false ||
        !await context.confirm(
          title: "Sign out ${_name(row)}?",
          action: "Sign out",
          icon: Symbols.logout_rounded,
          note: "This ends that device’s session for $user.",
        )) {
      return;
    }
    String? challenge;
    String? password;
    var dummy = false;
    var visited = false;
    for (var attempt = 0; attempt < 3;) {
      final AccountRow result = await _work(
        () => widget.service.revoke(
          id,
          challenge: challenge,
          password: password,
          dummy: dummy,
        ),
      );
      if (!mounted) return;
      challenge = result["session"] as String?;
      switch (result["stage"]) {
        case "done":
          await _reload();
          _info = _failed || _devices!.any((d) => d["id"] == id)
              ? "Sign-out requested. It may take a moment to show here."
              : null;
          return;
        case "m.login.password":
          password = await askText(
            context,
            title: "Confirm $user",
            label: "Matrix password",
            action: "Authenticate",
            secret: true,
          );
          if (password == null) return;
          dummy = false;
        case "m.login.dummy":
          password = null;
          dummy = true;
        case "m.login.sso":
          password = null;
          dummy = false;
          final bool opened = await _visit(
            result["page"]! as String,
            visited ? "Not approved yet" : "Approve in your browser",
            visited
                ? "Your server hasn’t had your approval."
                : "Your server asks you to confirm this on its own page.",
          );
          if (!opened || !mounted) return;
          final bool approved = await context.confirm(
            title: "Did you approve it?",
            action: "Approved",
            note: "Approve the sign-out in your browser, then come back here.",
            destructive: false,
          );
          if (!approved) return;
          visited = true;
          // As often as it takes: nothing is guessed at here.
          continue;
        default:
          _info = "Your server requires another sign-in method. Manage this device in your account portal.";
          return;
      }
      attempt++;
    }
    _info = "Authentication wasn’t confirmed. Try again.";
  });

  Future<void> _open(AccountRow row) async {
    final current = row["current"] == true;
    // Until the server has said it names no page, it is still offered.
    final bool noPage =
        _isElsewhere(row) &&
        _pages.containsKey(row["id"]) &&
        _pages[row["id"]] == null;
    final String? choice = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(_name(row)),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, "rename"),
            child: const Text("Rename"),
          ),
          if (!current && !noPage)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, "revoke"),
              child: Text(
                "Sign out this device",
                style: TextStyle(color: Theme.of(c).colorScheme.error),
              ),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == "rename") await _rename(row);
    if (choice == "revoke") await _revoke(row);
  }

  Widget _row(AccountRow row) => Consumer(
    builder: (context, ref, child) {
      final seen = row["seen"] as int?;
      final active = seen == null
          ? "Last activity unknown"
          : "Last active ${watchAgo(ref, DateTime.fromMillisecondsSinceEpoch(seen))}";
      return SettingsRow(
        _name(row),
        detail: "${row["id"]} · $active",
        onTap: _busy ? null : () => _open(row),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final List<AccountRow> devices = _devices ?? const <AccountRow>[];
    final List<AccountRow> here = devices
        .where((d) => d["current"] == true)
        .toList();
    final List<AccountRow> others = devices
        .where((d) => d["current"] != true)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text("Devices")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // Always in the list, so rows never shift when work starts.
            SizedBox(
              height: 4,
              child: _loading > 0 ? const LinearProgressIndicator() : null,
            ),
            if (_info case final String message)
              Padding(padding: const EdgeInsets.all(20), child: Text(message)),
            if (_failed)
              const SettingsGroup(null, [
                SettingsRow(
                  "Couldn’t load devices",
                  detail: "This list may be out of date.",
                ),
              ]),
            if (_pagesFailed &&
                others.any(
                  (d) => _isElsewhere(d) && !_pages.containsKey(d["id"]),
                ))
              SettingsGroup(null, [
                SettingsRow(
                  "Couldn’t check where devices sign out",
                  detail: "Your server didn’t answer. Tap to try again.",
                  onTap: _asking == null ? () => unawaited(_askPages()) : null,
                ),
              ]),
            if (here.isNotEmpty)
              SettingsGroup("This device", [for (final d in here) _row(d)]),
            if (others.isNotEmpty)
              SettingsGroup("Other devices", [for (final d in others) _row(d)]),
          ],
        ),
      ),
    );
  }
}
