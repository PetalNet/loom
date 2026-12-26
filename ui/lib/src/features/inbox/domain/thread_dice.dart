import "dart:convert";
import "dart:math" as math;

import "thread_lines.dart";

/// How often Loom says its own name or shows its logo, on a day like any
/// other and on one with lines of its own.
const usualOdds = .75;
const usualOddsOnADay = .5;

/// After this many of those in a row, something else comes.
const dryLimit = 5;

/// What part of the rest goes to a day's own lines together, to the drawings
/// together, and to each line that suits the moment, when none was just seen.
const dayShare = .7;
const double drawingShare = 1 / 12;
const momentShare = .14;

/// What is left of a line's odds after it was seen one, two, three… lines
/// ago. A day's own lines are meant to be seen often on it.
const cooling = [.1, .2, .4, .6, .8];
const coolingOnADay = [.5, .7, .85];

/// Picks what the thread says each time someone comes back to Loom, and keeps
/// what it needs to know for the next time.
class ThreadDice {
  new({math.Random? random}) : _random = random ?? math.Random();
  final math.Random _random;

  /// The last lines, newest first. Loom's name and logo are not counted.
  List<String> recent = [];

  /// How many times in a row it was the name or the logo.
  int usual = 0;

  /// How many lines there have been, up to the two that greet.
  int met = 0;
  DateTime? first;

  /// How likely each line is now, against the others.
  Map<Line, double> odds(Moment m) {
    final out = <Line, double>{};
    var sum = 0.0;
    // Each group's part is of what it and those before it add up to.
    void group(Luck luck, double Function(int count) total) {
      final List<Line> lines = [
        for (final l in threadLines)
          if (l.luck == luck && (l.when?.call(m) ?? true)) l,
      ];
      if (lines.isEmpty) return;
      final double all = total(lines.length);
      for (final l in lines) {
        final List<double> cool = luck == Luck.day && !l.brief
            ? coolingOnADay
            : cooling;
        final int ago = recent.indexOf(l.text);
        out[l] =
            all /
            lines.length *
            (ago >= 0 && ago < cool.length ? cool[ago] : 1);
      }
      sum += all;
    }

    double part(double share) => sum * share / (1 - share);
    group(Luck.pool, (n) => n.toDouble());
    group(Luck.drawing, (_) => part(drawingShare));
    group(Luck.moment, (n) => part(momentShare) * n);
    group(Luck.day, (_) => part(dayShare));
    return out;
  }

  Line roll(Moment m) {
    if (met < 2) {
      first ??= m.at;
      return Line(met++ == 0 ? welcome : hello);
    }
    final bool special = threadLines.any(
      (l) => l.luck == Luck.day && l.when!(m),
    );
    if (usual < dryLimit &&
        _random.nextDouble() < (special ? usualOddsOnADay : usualOdds)) {
      usual++;
      return Line(_random.nextInt(3) == 0 ? logo : home);
    }
    usual = 0;
    final Map<Line, double> all = odds(m);
    double left = _random.nextDouble() * all.values.reduce((a, b) => a + b);
    final Line pick = all.keys.firstWhere(
      (l) => (left -= all[l]!) < 0,
      orElse: () => all.keys.last,
    );
    recent = [pick.text, ...recent].take(cooling.length).toList();
    return pick;
  }

  Map<String, Object?> toJson() => {
    "recent": recent,
    "usual": usual,
    "met": met,
    "first": first?.toIso8601String(),
  };

  /// Takes up what [toJson] kept. Anything else leaves it as new.
  void restore(Object? json) {
    if (json case {
      "recent": final List<Object?> recent,
      "usual": final int usual,
      "met": final int met,
      "first": final String? first,
    }) {
      this.recent = [...recent.whereType<String>()];
      this.usual = usual;
      this.met = met;
      this.first = DateTime.tryParse(first ?? "");
    }
  }
}

/// [text] with [name] and the year [at] put in. The first word of a name is
/// greeted if the thread can tie it and it is short enough.
String spoken(String text, {required DateTime at, String? name}) {
  final String first = (name ?? "").trim().split(RegExp(r"\s+")).first;
  final String short = first.toLowerCase();
  final bool fits =
      RegExp(r"^[a-z][a-z0-9'.-]*$").hasMatch(short) &&
      text.length - "{name}".length + short.length <= longest;
  return text
      .replaceAll("{year}", "${at.year}")
      .replaceAll("{name}", fits ? short : "")
      .trim();
}

/// What [json] holds, or null when it is not JSON.
Object? decoded(String? json) {
  if (json == null) return null;
  try {
    return jsonDecode(json);
  } on FormatException {
    return null;
  }
}
