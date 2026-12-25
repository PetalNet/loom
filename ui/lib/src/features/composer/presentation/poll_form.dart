import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty, ObjectFlagProperty;
import "package:flutter/services.dart" show LengthLimitingTextInputFormatter;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../../components/loom_dialog.dart";
import "../../session/domain/session.dart";

/// The most answers a poll may have (MSC3381).
const pollAnswers = 20;

/// Writes a poll (#237) and hands it to [onSend], which says whether it was
/// taken: until it is, the form stays open with everything typed in it.
/// [canHide] offers keeping the results back until the poll ends.
Future<void> showPollForm(
  BuildContext context, {
  required bool canHide,
  required Future<bool> Function(PollDraft poll) onSend,
}) => showLoomDialog<void>(
  context: context,
  builder: (_) => PollForm(canHide: canHide, onSend: onSend),
);

class PollForm extends StatefulWidget {
  const new({required this.canHide, required this.onSend, super.key});
  final bool canHide;
  final Future<bool> Function(PollDraft poll) onSend;

  @override
  State<PollForm> createState() => _PollFormState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("canHide", value: canHide, ifTrue: "can hide results"))
      ..add(ObjectFlagProperty.has("onSend", onSend));
  }
}

typedef _Answer = ({TextEditingController text, FocusNode field});

class _PollFormState extends State<PollForm> {
  final _question = TextEditingController();
  late final List<_Answer> _answers = [_answer(), _answer()];
  bool _several = false;
  bool _hidden = false;
  bool _sending = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _question.addListener(_typed);
  }

  _Answer _answer() =>
      (text: TextEditingController()..addListener(_typed), field: FocusNode());

  void _drop(_Answer answer) {
    answer.text.dispose();
    answer.field.dispose();
  }

  @override
  void dispose() {
    _question.dispose();
    _answers.forEach(_drop);
    super.dispose();
  }

  /// Send and the way out both follow what is written.
  void _typed() => setState(() {});

  void _add() {
    final _Answer added = _answer();
    setState(() => _answers.add(added));
    added.field.requestFocus();
  }

  void _remove(_Answer answer) {
    setState(() => _answers.remove(answer));
    // Its field is still on screen until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => _drop(answer));
  }

  bool get _blank =>
      _question.text.trim().isEmpty &&
      _answers.every((a) => a.text.text.trim().isEmpty);

  /// What is written, without its empty answers, or null while it lacks a
  /// question or any answer.
  PollDraft? get _draft {
    final String question = _question.text.trim();
    final List<String> answers = [
      for (final a in _answers)
        if (a.text.text.trim() case final text when text.isNotEmpty) text,
    ];
    if (question.isEmpty || answers.isEmpty) return null;
    return (
      question: question,
      answers: answers,
      maxSelections: _several ? answers.length : 1,
      disclosed: !_hidden,
    );
  }

  Future<void> _send(PollDraft poll) async {
    setState(() {
      _sending = true;
      _failed = false;
    });
    final bool sent = await widget.onSend(poll);
    if (!mounted) return;
    if (sent) {
      Navigator.pop(context);
    } else {
      setState(() {
        _sending = false;
        _failed = true;
      });
    }
  }

  Future<void> _leave() async {
    if (_sending) return;
    final bool ok = await context.confirm(
      title: "Discard this poll?",
      action: "Discard",
      icon: Symbols.ballot_rounded,
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final PollDraft? draft = _draft;
    return PopScope(
      canPop: _blank && !_sending,
      onPopInvokedWithResult: (left, _) {
        if (!left) unawaited(_leave());
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LoomDialogHeader(title: "New poll"),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  TextField(
                    controller: _question,
                    autofocus: true,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    inputFormatters: [LengthLimitingTextInputFormatter(500)],
                    decoration: const InputDecoration(labelText: "Question"),
                  ),
                  for (final (i, answer) in _answers.indexed)
                    TextField(
                      key: ObjectKey(answer.text),
                      controller: answer.text,
                      focusNode: answer.field,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.next,
                      inputFormatters: [LengthLimitingTextInputFormatter(200)],
                      decoration: InputDecoration(
                        labelText: "Answer ${i + 1}",
                        suffixIcon: _answers.length == 1
                            ? null
                            : IconButton(
                                onPressed: () => _remove(answer),
                                tooltip: "Remove answer ${i + 1}",
                                icon: const Icon(Symbols.close_rounded),
                              ),
                      ),
                    ),
                  if (_answers.length < pollAnswers)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _add,
                        icon: const Icon(Symbols.add_rounded),
                        label: const Text("Add answer"),
                      ),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text("Allow several answers"),
                    value: _several,
                    onChanged: (on) => setState(() => _several = on),
                  ),
                  if (widget.canHide)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text("Hide results until it ends"),
                      value: _hidden,
                      onChanged: (on) => setState(() => _hidden = on),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: _failed
                      ? Semantics(
                          liveRegion: true,
                          child: Text(
                            "Poll not sent. Try again.",
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                FilledButton(
                  onPressed: draft == null || _sending
                      ? null
                      : () => unawaited(_send(draft)),
                  child: const Text("Send"),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
