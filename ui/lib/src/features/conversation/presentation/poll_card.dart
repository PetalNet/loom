import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, ObjectFlagProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/domain/session.dart";

/// How many people voted in [poll]: someone who chose two answers counts
/// once.
int pollVoters(Poll poll) => {for (final a in poll.answers) ...a.voters}.length;

/// The answers to send when [id] is tapped, or null when the tap changes
/// nothing. A poll with one choice swaps to the tapped answer, and tapping
/// the chosen one again takes the vote back; a poll with several adds or
/// drops the tapped answer, up to its limit.
List<String>? pollTap(Poll poll, String id) {
  if (poll.ended) return null;
  final List<String> mine = [
    for (final a in poll.answers)
      if (a.mine) a.id,
  ];
  if (mine.contains(id)) return mine..remove(id);
  if (poll.maxSelections <= 1) return [id];
  return mine.length < poll.maxSelections ? [...mine, id] : null;
}

/// What the line under a poll's answers says.
String pollStatus(Poll poll) {
  String votes(int n) => n == 1 ? "1 vote" : "$n votes";
  final int n = pollVoters(poll);
  if (poll.ended) return "Final result · ${votes(n)}";
  final String? limit = poll.maxSelections > 1 && poll.answers.length > 1
      ? "Choose up to ${poll.maxSelections}"
      : null;
  final String count = poll.revealed
      ? (n == 0 ? "No votes yet" : votes(n))
      : "Results show when the poll ends";
  return [?limit, count].join(" · ");
}

/// A poll in a bubble (#237): its question, an answer on each row with its
/// share of the voters as a bar behind it, and a line of status. A tap on an
/// answer votes through [onVote], which is null where nobody can vote from
/// here; the rows then only show the result.
class PollCard extends StatelessWidget {
  const new(
    this.poll, {
    required this.ink,
    required this.accent,
    this.onVote,
    super.key,
  });
  final Poll poll;

  /// The bubble's text colour.
  final Color ink;

  /// The colour of this account's own choice.
  final Color accent;

  /// Sends these answer IDs as this account's vote; none takes it back.
  final ValueChanged<List<String>>? onVote;

  /// Wide enough for a short answer and its count on any phone; the bubble
  /// narrows it where there is less room.
  static const width = 264.0;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Poll>("poll", poll))
      ..add(ColorProperty("ink", ink))
      ..add(ColorProperty("accent", accent))
      ..add(
        ObjectFlagProperty<ValueChanged<List<String>>?>.has("onVote", onVote),
      );
  }

  @override
  Widget build(BuildContext c) {
    final int total = pollVoters(poll);
    final int most = poll.answers.fold(
      0,
      (most, a) => a.voters.length > most ? a.voters.length : most,
    );
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Symbols.ballot_rounded, size: 18, color: ink),
              ),
              Expanded(
                child: Text(
                  poll.question,
                  style: type(15, FontWeight.w600, ink).copyWith(height: 1.3),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final (i, a) in poll.answers.indexed) ...[
            if (i > 0) const SizedBox(height: 6),
            _Answer(
              a,
              ink: ink,
              accent: accent,
              several: poll.maxSelections > 1,
              ended: poll.ended,
              // Counts and bars only once the poll tells its results.
              share: !poll.revealed
                  ? null
                  : total == 0
                  ? 0
                  : a.voters.length / total,
              leads: poll.ended && most > 0 && a.voters.length == most,
              onTap: switch ((onVote, pollTap(poll, a.id))) {
                (
                  final ValueChanged<List<String>> vote?,
                  final List<String> answers?,
                ) =>
                  () => vote(answers),
                _ => null,
              },
            ),
          ],
          const SizedBox(height: 8),
          Text(
            pollStatus(poll),
            style: type(12, FontWeight.w400, ink.withValues(alpha: .72)),
          ),
        ],
      ),
    );
  }
}

class _Answer extends StatelessWidget {
  const new(
    this.answer, {
    required this.ink,
    required this.accent,
    required this.several,
    required this.ended,
    required this.share,
    required this.leads,
    required this.onTap,
  });
  final PollAnswer answer;
  final Color ink;
  final Color accent;

  /// More than one answer may be chosen: a box rather than a ring.
  final bool several;
  final bool ended;

  /// This answer's part of everyone who voted, or null while results are
  /// kept back.
  final double? share;

  /// It has the most votes of a poll that ended.
  final bool leads;
  final VoidCallback? onTap;

  static const _radius = BorderRadius.all(Radius.circular(12));

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<PollAnswer>("answer", answer))
      ..add(ColorProperty("ink", ink))
      ..add(ColorProperty("accent", accent))
      ..add(DiagnosticsProperty<bool>("several", several))
      ..add(DiagnosticsProperty<bool>("ended", ended))
      ..add(DiagnosticsProperty<double?>("share", share))
      ..add(DiagnosticsProperty<bool>("leads", leads))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap));
  }

  @override
  Widget build(BuildContext c) {
    final bool mine = answer.mine;
    final int count = answer.voters.length;
    // One clock for the bar, the mark and the tint, so they move together;
    // none at all where motion is reduced.
    final Duration motion = c.motion;
    final IconData mark = mine
        ? (several
              ? Symbols.check_box_rounded
              : Symbols.radio_button_checked_rounded)
        : (several
              ? Symbols.check_box_outline_blank_rounded
              : Symbols.radio_button_unchecked_rounded);
    return Semantics(
      button: onTap != null,
      // A screen reader hears the choice and the count with the answer.
      inMutuallyExclusiveGroup: !several,
      checked: mine,
      label: share == null
          ? answer.text
          : "${answer.text}, ${count == 1 ? "1 vote" : "$count votes"}",
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: ClipRRect(
          borderRadius: _radius,
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedContainer(
                  duration: motion,
                  curve: Curves.easeOutCubic,
                  color: (mine ? accent : ink).withValues(alpha: .08),
                ),
              ),
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: share ?? 0),
                  duration: motion,
                  curve: Curves.easeOutCubic,
                  builder: (_, value, _) => FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: value.clamp(0, 1),
                    child: AnimatedContainer(
                      duration: motion,
                      curve: Curves.easeOutCubic,
                      color: (mine ? accent : ink).withValues(alpha: .18),
                    ),
                  ),
                ),
              ),
              InkWell(
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      spacing: 8,
                      children: [
                        // A poll that ended has nothing left to choose:
                        // only this account's own choice keeps its mark,
                        // and the space stays so the answers line up.
                        SizedBox.square(
                          dimension: 20,
                          child: AnimatedSwitcher(
                            duration: motion,
                            child: ended && !mine
                                ? const SizedBox.shrink()
                                : Icon(
                                    mark,
                                    key: ValueKey(mark),
                                    size: 20,
                                    fill: mine ? 1 : 0,
                                    color: mine
                                        ? accent
                                        : ink.withValues(alpha: .72),
                                  ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            answer.text,
                            style: type(
                              14,
                              leads ? FontWeight.w600 : FontWeight.w400,
                              ink,
                            ).copyWith(height: 1.3),
                          ),
                        ),
                        if (share != null)
                          Text(
                            "$count",
                            style:
                                type(
                                  13,
                                  leads ? FontWeight.w600 : FontWeight.w500,
                                  ink.withValues(alpha: .8),
                                ).copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
