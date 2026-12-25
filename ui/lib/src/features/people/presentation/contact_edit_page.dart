import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/address_book.dart";
import "../domain/people_book.dart";
import "contact_backdrop.dart";
import "contact_media_viewer.dart";

const _phoneLabels = ["mobile", "home", "work"];
const _emailLabels = ["email", "work", "personal"];

class _EditableField {
  new({required this.label, required String initial})
    : controller = TextEditingController(text: initial),
      focusNode = FocusNode();

  String label;
  final TextEditingController controller;
  final FocusNode focusNode;

  void dispose() {
    controller.dispose();
    focusNode.dispose();
  }
}

/// Apple-calm Material 3 full-page editor for a contact's structured details
/// (name, phone numbers, emails) plus direct access to avatar & banner editors.
class ContactEditPage extends ConsumerStatefulWidget {
  const new({required this.contact, super.key});

  final Contact contact;

  @override
  ConsumerState<ContactEditPage> createState() => _ContactEditPageState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Contact>("contact", contact));
  }
}

class _ContactEditPageState extends ConsumerState<ContactEditPage> {
  late final TextEditingController _first;
  late final TextEditingController _last;
  final List<_EditableField> _phones = [];
  final List<_EditableField> _emails = [];
  bool _saving = false;

  @override
  void initState() {
    final LoomSession session = ref.read(currentSessionProvider);
    super.initState();
    final AddressBook book = ref.read(addressBookProvider(session));
    final String id = book.store.root(widget.contact.id);
    final Contact p =
        book.cards.where((c) => c.id == id).firstOrNull ?? widget.contact;
    final (String, String) parts = _splitName(p.name);
    _first = TextEditingController(text: parts.$1);
    _last = TextEditingController(text: parts.$2);

    final Map<String, String> savedLabels = book.handleLabels(id);
    final seenPhones = <String>{};
    final seenEmails = <String>{};
    for (final String h in book.handles(id)) {
      if (h.startsWith("tel:")) {
        final String raw = h.substring(4).trim();
        final String key = mergeKey(h) ?? h.toLowerCase();
        if (raw.isEmpty || !seenPhones.add(key)) continue;
        final String label =
            savedLabels[key] ?? savedLabels[h] ?? _phoneLabels.first;
        _phones.add(_EditableField(label: label, initial: raw));
      } else if (h.startsWith("mailto:")) {
        final String raw = h.substring(7).trim();
        final String key = mergeKey(h) ?? h.toLowerCase();
        if (raw.isEmpty || !seenEmails.add(key)) continue;
        final String label =
            savedLabels[key] ?? savedLabels[h] ?? _emailLabels.first;
        _emails.add(_EditableField(label: label, initial: raw));
      }
    }
  }

  static (String, String) _splitName(String full) {
    final String trimmed = full.trim();
    if (trimmed.isEmpty) return ("", "");
    final int idx = trimmed.indexOf(RegExp(r"\s+"));
    if (idx < 0) return (trimmed, "");
    return (trimmed.substring(0, idx).trim(), trimmed.substring(idx).trim());
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    for (final _EditableField field in _phones) {
      field.dispose();
    }
    for (final _EditableField field in _emails) {
      field.dispose();
    }
    super.dispose();
  }

  void _cycleLabel(_EditableField field, List<String> cycle) {
    final int idx = cycle.indexOf(field.label);
    setState(() {
      field.label = cycle[(idx + 1) % cycle.length];
    });
  }

  void _addPhone() {
    final field = _EditableField(label: _phoneLabels.first, initial: "");
    setState(() => _phones.add(field));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) field.focusNode.requestFocus();
    });
  }

  void _addEmail() {
    final field = _EditableField(label: _emailLabels.first, initial: "");
    setState(() => _emails.add(field));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) field.focusNode.requestFocus();
    });
  }

  void _removeField(List<_EditableField> list, int index) {
    final _EditableField removed = list.removeAt(index);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
  }

  Future<void> _save() async {
    final LoomSession session = ref.read(currentSessionProvider);
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final AddressBook book = ref.read(addressBookProvider(session));
      final String id = book.store.root(widget.contact.id);
      final String combinedName = [
        _first.text.trim(),
        _last.text.trim(),
      ].where((s) => s.isNotEmpty).join(" ");

      final lines = <String>[];
      final labels = <String, String>{};
      for (final _EditableField f in _phones) {
        final String v = f.controller.text.trim();
        if (v.isEmpty) continue;
        lines.add(v);
        final String key = mergeKey("tel:$v") ?? "tel:${v.toLowerCase()}";
        labels[key] = f.label;
      }
      for (final _EditableField f in _emails) {
        final String v = f.controller.text.trim();
        if (v.isEmpty) continue;
        lines.add(v);
        final String key = mergeKey("mailto:$v") ?? "mailto:${v.toLowerCase()}";
        labels[key] = f.label;
      }

      book.store
        ..save(id)
        ..put("name/$id", combinedName)
        ..put("edited/$id", lines.join("\n"))
        ..put("labels/$id", labels.isEmpty ? null : jsonEncode(labels));
      await book.commit();
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmRemove(AddressBook book, Contact p, String id) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text("Remove from Loom?"),
        content: Text(
          "Removes ${p.name} from your Loom Contacts without deleting your phone contacts or chats.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text("Cancel"),
          ),
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.errorContainer,
              foregroundColor: Theme.of(c).colorScheme.onErrorContainer,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text("Remove"),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    book.store
      ..pin(id, false)
      ..put("saved/$id", false);
    await book.commit();
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final AddressBook book = ref.watch(addressBookProvider(session));
    final String id = book.store.root(widget.contact.id);
    final Contact p =
        book.cards.where((c) => c.id == id).firstOrNull ?? widget.contact;
    final hasBanner = book.banner(id) != null;
    final bool saved = book.store.saved(id);

    final page = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: cs.surface.withValues(alpha: 0),
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leadingWidth: 92,
        leading: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text("Cancel"),
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(68, 36),
                padding: const EdgeInsets.symmetric(horizontal: 18),
              ),
              onPressed: _saving ? null : _save,
              child: const Text("Done"),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
              children: [
                Column(
                  children: [
                    GestureDetector(
                      onTap: () => unawaited(
                        context.openPage<void>(
                          ContactMediaViewer.avatar(contact: p),
                        ),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.34),
                              blurRadius: 24,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Avatar(
                          p,
                          size: 94,
                          badges: false,
                          shownAt: contactPhotoSize,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => unawaited(
                        context.openPage<void>(
                          ContactMediaViewer.banner(contact: p),
                        ),
                      ),
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            Icon(
                              Symbols.panorama_rounded,
                              size: 16,
                              color: cs.primary,
                            ),
                            Text(
                              hasBanner ? "Edit banner" : "Add banner",
                              style: type(12.5, FontWeight.w600, cs.onSurface),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _GroupedCard(
                  children: [
                    _PlainInputRow(
                      controller: _first,
                      hint: "First name",
                      textCapitalization: TextCapitalization.words,
                    ),
                    _PlainInputRow(
                      controller: _last,
                      hint: "Last name",
                      textCapitalization: TextCapitalization.words,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _GroupedCard(
                  children: [
                    for (var i = 0; i < _phones.length; i++)
                      _LabeledInputRow(
                        field: _phones[i],
                        hint: "Phone number",
                        keyboardType: TextInputType.phone,
                        onCycleLabel: () =>
                            _cycleLabel(_phones[i], _phoneLabels),
                        onRemove: () => _removeField(_phones, i),
                      ),
                    _AddFieldRow(label: "add phone", onTap: _addPhone),
                  ],
                ),
                const SizedBox(height: 14),
                _GroupedCard(
                  children: [
                    for (var i = 0; i < _emails.length; i++)
                      _LabeledInputRow(
                        field: _emails[i],
                        hint: "Email address",
                        keyboardType: TextInputType.emailAddress,
                        onCycleLabel: () =>
                            _cycleLabel(_emails[i], _emailLabels),
                        onRemove: () => _removeField(_emails, i),
                      ),
                    _AddFieldRow(label: "add email", onTap: _addEmail),
                  ],
                ),
                if (saved) ...[
                  const SizedBox(height: 18),
                  Material(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => unawaited(_confirmRemove(book, p, id)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Text(
                          "Remove from Loom",
                          textAlign: TextAlign.center,
                          style: type(15, FontWeight.w500, cs.error),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return ContactBackdrop(contact: p, child: page);
  }
}

class _GroupedCard extends StatelessWidget {
  const new({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color hairline = cs.outlineVariant.withValues(alpha: 0.35);
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, thickness: 1, color: hairline),
          ],
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<List<Widget>>("children", children));
  }
}

class _PlainInputRow extends StatelessWidget {
  const new({
    required this.controller,
    required this.hint,
    this.textCapitalization = TextCapitalization.none,
  });

  final TextEditingController controller;
  final String hint;
  final TextCapitalization textCapitalization;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: TextField(
        controller: controller,
        textCapitalization: textCapitalization,
        style: type(15, FontWeight.w400, cs.onSurface),
        decoration: InputDecoration(
          filled: false,
          hintText: hint,
          hintStyle: type(15, FontWeight.w400, cs.onSurfaceVariant),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 13),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        DiagnosticsProperty<TextEditingController>("controller", controller),
      )
      ..add(StringProperty("hint", hint))
      ..add(
        DiagnosticsProperty<TextCapitalization>(
          "textCapitalization",
          textCapitalization,
        ),
      );
  }
}

class _LabeledInputRow extends StatelessWidget {
  const new({
    required this.field,
    required this.hint,
    required this.keyboardType,
    required this.onCycleLabel,
    required this.onRemove,
  });

  final _EditableField field;
  final String hint;
  final TextInputType keyboardType;
  final VoidCallback onCycleLabel;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      child: Row(
        spacing: 10,
        children: [
          Tooltip(
            message: "Remove $hint",
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onRemove,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: cs.error,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Symbols.remove_rounded,
                  size: 16,
                  color: cs.onError,
                ),
              ),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onCycleLabel,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 66),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      field.label,
                      style: type(13, FontWeight.w500, cs.primary),
                    ),
                    Icon(
                      Symbols.chevron_right_rounded,
                      size: 16,
                      color: cs.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: TextField(
              controller: field.controller,
              focusNode: field.focusNode,
              keyboardType: keyboardType,
              style: type(15, FontWeight.w400, cs.onSurface).merge(figures),
              decoration: InputDecoration(
                filled: false,
                hintText: hint,
                hintStyle: type(15, FontWeight.w400, cs.onSurfaceVariant),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", field.label))
      ..add(StringProperty("hint", hint))
      ..add(DiagnosticsProperty<TextInputType>("keyboardType", keyboardType))
      ..add(DiagnosticsProperty<VoidCallback>("onCycleLabel", onCycleLabel))
      ..add(DiagnosticsProperty<VoidCallback>("onRemove", onRemove));
  }
}

class _AddFieldRow extends StatelessWidget {
  const new({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          spacing: 12,
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: cs.primary,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(Symbols.add_rounded, size: 16, color: cs.onPrimary),
            ),
            Text(label, style: type(15, FontWeight.w500, cs.onSurface)),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(FlagProperty("enabled", value: true, ifTrue: "enabled"))
      ..add(DiagnosticsProperty<VoidCallback>("onTap", onTap));
  }
}
