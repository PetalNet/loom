import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty,
        ValueListenable;
import "package:flutter/services.dart" show LengthLimitingTextInputFormatter;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../../components/loom_dialog.dart";
import "../../session/domain/session.dart";

/// What a chat's network takes of a poll: how many `answers`, how many
/// characters in each, and whether two may `repeat` the same words. `network`
/// is what its reasons call it, null where there is no name to give.
typedef PollLimits = ({int answers, int length, bool repeat, String? network});

PollLimits pollLimits(RoomSummary? room) => (
  answers: room?.pollMaxAnswers ?? 20,
  length: room?.pollAnswerLength ?? 200,
  repeat: room?.pollRepeats ?? true,
  network: switch (networkOf(room?.network ?? "matrix")) {
    Network.matrix || Network.bridge => null,
    final Network network => network.label,
  },
);

/// What a chat's polls can be.
typedef PollRules = ({bool canHide, PollLimits limits});

/// Writes a poll (#237) and hands it to [onSend], which says whether it was
/// taken: until it is, the form stays open with everything typed in it.
/// `canHide` offers keeping the results back until the poll ends. What is
/// past `limits` is said under its answer and cannot be sent: a bridge would
/// refuse the poll only once this form is gone. The form follows both, which
/// can change while it is written.
Future<void> showPollForm(
  BuildContext context, {
  required ValueListenable<PollRules> takes,
  required Future<bool> Function(PollDraft poll) onSend,
}) => showLoomDialog<void>(
  context: context,
  builder: (_) => ValueListenableBuilder(
    valueListenable: takes,
    builder: (_, now, _) =>
        PollForm(canHide: now.canHide, limits: now.limits, onSend: onSend),
  ),
);

class PollForm extends StatefulWidget {
  const new({
    required this.canHide,
    required this.limits,
    required this.onSend,
    super.key,
  });
  final bool canHide;
  final PollLimits limits;
  final Future<bool> Function(PollDraft poll) onSend;

  @override
  State<PollForm> createState() => _PollFormState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("canHide", value: canHide, ifTrue: "can hide results"))
      ..add(DiagnosticsProperty<PollLimits>("limits", limits))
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

  /// Send was pressed since the results could no longer be hidden.
  bool _knows = false;

  /// The person asked to hide the results, and the chat takes that no more.
  bool get _exposed => _hidden && !widget.canHide;

  @override
  void initState() {
    super.initState();
    _question.addListener(_typed);
  }

  @override
  void didUpdateWidget(PollForm old) {
    super.didUpdateWidget(old);
    if (old.canHide != widget.canHide) _knows = false;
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

  /// Where the limits are, in the words of the reasons below.
  String get _where => switch (widget.limits.network) {
    final String network? => "on $network",
    null => "here",
  };

  /// Why the network would refuse [answer], or null. Characters are counted
  /// as the core does: by code point, without the space around
  /// them.
  String? _wrong(_Answer answer) {
    final String text = answer.text.text.trim();
    if (text.isEmpty) return null;
    if (text.runes.length > widget.limits.length) {
      return "At most ${widget.limits.length} characters $_where.";
    }
    final bool repeats = _answers
        .takeWhile((a) => a != answer)
        .any((a) => a.text.text.trim() == text);
    return repeats && !widget.limits.repeat
        ? "Each answer must be different $_where."
        : null;
  }

  /// What is written, without its empty answers, or null while it lacks a
  /// question or any answer, or has more or others than the network takes.
  PollDraft? get _draft {
    final String question = _question.text.trim();
    final List<String> answers = [
      for (final a in _answers)
        if (a.text.text.trim() case final text when text.isNotEmpty) text,
    ];
    if (question.isEmpty || answers.isEmpty) return null;
    if (answers.length > widget.limits.answers) return null;
    if (_answers.any((a) => _wrong(a) != null)) return null;
    return (
      question: question,
      answers: answers,
      maxSelections: _several ? answers.length : 1,
      disclosed: !(_hidden && widget.canHide),
    );
  }

  Future<void> _send(PollDraft poll) async {
    // It would go out other than as asked: the first press only says so.
    if (_exposed && !_knows) {
      return setState(() {
        _knows = true;
        _failed = false;
      });
    }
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

  /// What the person has to know beside the Send button.
  String? get _notice {
    if (_failed && (_knows || !_exposed)) return "Poll not sent. Try again.";
    if (!_exposed) return null;
    return [
      if (_failed) "Poll not sent.",
      "The results can't be hidden $_where.",
      if (_knows) "Press Send again to let everyone see them.",
    ].join(" ");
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
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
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
                      decoration: InputDecoration(
                        labelText: "Answer ${i + 1}",
                        errorText: _wrong(answer),
                        errorMaxLines: 3,
                        suffixIcon: _answers.length == 1
                            ? null
                            : IconButton(
                                onPressed: () => _remove(answer),
                                tooltip: "Remove answer ${i + 1}",
                                icon: const Icon(Symbols.close_rounded),
                              ),
                      ),
                    ),
                  if (_answers.length < widget.limits.answers)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _add,
                        icon: const Icon(Symbols.add_rounded),
                        label: const Text("Add answer"),
                      ),
                    )
                  else
                    Text(
                      "Polls $_where have up to "
                      "${widget.limits.answers} answers.",
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: _answers.length > widget.limits.answers
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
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
                  child: switch (_notice) {
                    final String notice => Semantics(
                      liveRegion: true,
                      child: Text(
                        notice,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                    null => const SizedBox.shrink(),
                  },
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
