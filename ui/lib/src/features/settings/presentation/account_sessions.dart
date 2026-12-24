import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, IterableProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/ago.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../session/domain/session.dart";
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
class AccountSessions extends StatefulWidget {
  const new({
    required this.session,
    required this.service,
    this.initial,
    super.key,
  });
  final LoomSession session;
  final AccountService service;

  /// What the account page already loaded, shown until this page's own
  /// refresh answers.
  final List<AccountRow>? initial;

  @override
  State<AccountSessions> createState() => _Sessions();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<AccountService>("service", service))
      ..add(IterableProperty<AccountRow>("initial", initial));
  }
}

class _Sessions extends State<AccountSessions> {
  late List<AccountRow>? _devices = widget.initial;
  bool _failed = false;
  bool _busy = false;
  int _loading = 0;
  String? _info;

  @override
  void initState() {
    super.initState();
    unawaited(_run(() async {}));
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
    } on Object {
      _failed = true;
    }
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

  Future<void> _revoke(AccountRow row) => _run(() async {
    final id = row["id"]! as String;
    final String user = widget.session.userId();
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
    for (var attempt = 0; attempt < 3; attempt++) {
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
        default:
          _info = "Your server requires another sign-in method. Manage this device in your account portal.";
          return;
      }
    }
    _info = "Authentication wasn’t confirmed. Try again.";
  });

  Future<void> _open(AccountRow row) async {
    final current = row["current"] == true;
    final String? choice = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(_name(row)),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, "rename"),
            child: const Text("Rename"),
          ),
          if (!current)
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

  Widget _row(AccountRow row) {
    final seen = row["seen"] as int?;
    final active = seen == null
        ? "Last activity unknown"
        : "Last active ${ago(DateTime.fromMillisecondsSinceEpoch(seen), DateTime.now()).$1}";
    return SettingsRow(
      _name(row),
      detail: "${row["id"]} · $active",
      onTap: _busy ? null : () => _open(row),
    );
  }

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
