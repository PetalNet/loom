// What the thread can say, and how often.
import "dart:math";

import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/inbox/domain/thread_dice.dart";
import "package:loom_ui_shell/src/features/inbox/domain/thread_lines.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/thread_track.dart";

ThreadDice _dice(int seed) => ThreadDice(random: Random(seed))..met = 2;

List<String> _now(Luck luck, Moment m) => [
  for (final l in threadLines)
    if (l.luck == luck && l.when!(m)) l.text,
];

List<String> _day(int y, int month, int d) =>
    _now(Luck.day, Moment(DateTime(y, month, d, 23, 59)));

void main() {
  final day = Moment(DateTime(2027, 7, 14, 15));
  final xmas = Moment(DateTime(2027, 12, 20, 15));

  test("every line fits, can be tied, and is there once", () {
    final List<String> all = [for (final l in threadLines) l.text];
    expect(all.toSet().length, all.length);
    for (final String text in [
      ...all,
      for (final l in threadLines) ?l.then,
      home,
      logo,
      welcome,
      mended,
    ]) {
      final String said = spoken(text, at: DateTime(2027));
      expect(said.length, lessThanOrEqualTo(longest), reason: said);
      expect(canTie(said), isTrue, reason: said);
      for (final double width in [320, 360, 412, 600]) {
        final track = ThreadTrack(said, width, 100);
        // Clear of the view's name and of the picture.
        expect(track.wordLeft, greaterThan(width / 2 - 51), reason: said);
        expect(track.wordRight, lessThan(width - 80), reason: said);
      }
    }
  });

  test("the odds, on a day like any other and on a holiday", () {
    for (final (Moment at, double stay) in [
      (day, usualOdds),
      (xmas, usualOddsOnADay),
    ]) {
      final ThreadDice dice = _dice(1);
      final count = <Luck, int>{};
      var usual = 0;
      const n = 20000;
      for (var i = 0; i < n; i++) {
        final Line line = dice.roll(at);
        if (line.text == home || line.text == logo) {
          usual++;
        } else {
          count.update(line.luck, (c) => c + 1, ifAbsent: () => 1);
        }
      }
      // The line after five usual ones takes a little off.
      expect(usual / n, inInclusiveRange(stay - .07, stay));
      if (at == day) {
        expect(count[Luck.drawing]! / n, closeTo(.025, .008));
        expect(count[Luck.day], isNull);
      } else {
        expect(count[Luck.day]! / n, inInclusiveRange(.24, .38));
      }
    }
  });

  test("never more than five usual ones in a row", () {
    final ThreadDice dice = _dice(2);
    var run = 0;
    var most = 0;
    for (var i = 0; i < 20000; i++) {
      final String text = dice.roll(day).text;
      run = text == home || text == logo ? run + 1 : 0;
      most = max(most, run);
    }
    expect(most, dryLimit);
  });

  test("a line just seen comes back step by step, a day's own sooner", () {
    double left(String text, int ago, Moment at) {
      final Line line = threadLines.singleWhere((l) => l.text == text);
      final ThreadDice dice = _dice(3)
        ..recent = [for (var i = 1; i < ago; i++) "other $i", text];
      return dice.odds(at)[line]! / _dice(3).odds(at)[line]!;
    }

    expect(
      [for (var i = 1; i < 7; i++) left("string theory", i, xmas)],
      [
        for (final x in [...cooling, 1.0]) closeTo(x, 1e-9),
      ],
    );
    expect(
      [for (var i = 1; i < 5; i++) left("merry knitmas", i, xmas)],
      [
        for (final x in [...coolingOnADay, 1.0]) closeTo(x, 1e-9),
      ],
    );
    final pride = Moment(DateTime(2027, 6, 1, 15));
    expect(left("happy pride", 1, pride), closeTo(cooling.first, 1e-9));
    // The usual ones never count as seen.
    final ThreadDice dice = _dice(4);
    for (var i = 0; i < 500; i++) {
      dice.roll(day);
    }
    expect(dice.recent, hasLength(5));
    expect(dice.recent, isNot(anyOf(contains(home), contains(logo))));
  });

  test("welcome, then hello, then the rest, also after a restart", () {
    final a = ThreadDice(random: Random(5));
    expect(a.roll(day).text, welcome);
    final b = ThreadDice(random: Random(5))..restore(a.toJson());
    expect(b.roll(day).text, hello);
    expect(b.met, 2);
    expect(b.first, day.at);
    expect(decoded("not json"), isNull);
    expect((ThreadDice()..restore(decoded('{"met": "x"}'))).met, 0);
    String greet(String? name) => spoken(hello, at: day.at, name: name);
    expect(greet("Wren Calloway"), "hey wren");
    expect(greet("O'Neil B"), "hey o'neil");
    for (final String? name in [
      null,
      "  ",
      "李雷",
      "Bartholomewsonne",
      "@wren",
    ]) {
      expect(greet(name), "hey", reason: "$name");
    }
  });

  test("the days", () {
    expect(_day(2027, 6, 1), ["happy pride"]);
    for (final (int y, int m, int d) in [
      (2027, 6, 2),
      (2027, 5, 31),
      (2026, 12, 26),
      (2027, 12, 17),
      (2027, 11, 27),
      (2027, 3, 25),
      (2027, 3, 30),
    ]) {
      expect(_day(y, m, d), isEmpty, reason: "$y-$m-$d");
    }
    expect(_day(2026, 12, 25), contains("merry knitmas"));
    expect(_day(2026, 12, 31), contains("new yarn's eve"));
    expect(_day(2027, 1, 1), contains("hello {year}"));
    expect(spoken("hello {year}", at: DateTime(2027)), "hello 2027");
    // Hanukkah of 2027 goes on into the new year.
    expect(_day(2028, 1, 1), contains("happy hanukkah"));
    expect(_day(2028, 1, 2), isNot(contains("happy hanukkah")));
    expect(_day(2028, 2, 29), contains("leap day!"));
    for (final d in [24, 25, 26]) {
      expect(_day(2027, 11, d), ["gobble gobble"]);
    }
    // Easter Sunday is 28 March 2027, 16 April 2028 and 1 April 2029.
    for (final (int y, int m, int d) in [
      (2027, 3, 26),
      (2027, 3, 28),
      (2027, 3, 29),
      (2028, 4, 16),
      (2029, 4, 1),
    ]) {
      expect(_day(y, m, d), contains("hoppy easter"), reason: "$y-$m-$d");
    }
  });

  test("the moments", () {
    List<String> at(DateTime t, {int away = 0}) => _now(
      Luck.moment,
      Moment(
        t,
        away: Duration(days: away),
        age: const Duration(days: 90),
      ),
    );
    expect(at(DateTime(2027, 7, 12, 8)), [
      "good morning",
      "ugh, monday",
      "new week!",
    ]);
    expect(at(DateTime(2027, 7, 14, 2)), ["still up?", "night owl"]);
    expect(at(day.at, away: 4), ["welcome back"]);
    expect(at(day.at, away: 30), ["long time no sew"]);
    expect(_now(Luck.moment, Moment(day.at, age: const Duration(days: 2))), [
      "nice to knit you",
    ]);
    expect(_now(Luck.moment, Moment(day.at, grown: true)), ["new thread"]);
  });
}
