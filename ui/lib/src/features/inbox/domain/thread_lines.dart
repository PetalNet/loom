/// What the Loom thread at the top of the inbox can say.
///
/// To add a line, add a [Line] to [threadLines]. It may be up to [longest]
/// characters, of the letters, digits and marks on an English keyboard or one
/// of the drawings below; `test/thread_lines_test.dart` checks all of them.
/// How often each comes up is in `thread_dice.dart`.
library;

/// The most characters a line may have.
const longest = 17;

/// What the thread does once it has tied a line. Each happens once.
enum Act {
  none,

  /// Three loops wave, as if someone were typing.
  wiggle,

  /// It droops twice, nodding off.
  nod,

  /// It hums like a string.
  hum,

  /// Its colours run once around.
  flow,

  /// It twangs harder when it is tapped.
  twang,

  /// It pulls tight, and stays so: a network is down.
  knot,
}

/// Where a line comes from, which sets its odds.
enum Luck {
  /// The big pool. All are as likely.
  pool,

  /// The drawings: together a small part of the pool.
  drawing,

  /// Suits this moment, and is likelier for it.
  moment,

  /// Belongs to this day, and comes up often on it.
  day,
}

/// What a line's [Line.when] can go by.
class Moment {
  const new(this.at, {this.away = Duration.zero, this.age, this.grown = false});

  /// The local time.
  final DateTime at;

  /// How long Loom had not been open.
  final Duration away;

  /// How long ago Loom was first opened on this device.
  final Duration? age;

  /// Another network has been connected since the last line.
  final bool grown;
}

class Line {
  const new(this.text, {this.act = Act.none, this.then})
    : luck = Luck.pool,
      when = null,
      brief = false;

  const new drawing(this.text, {this.then})
    : luck = Luck.drawing,
      act = Act.none,
      when = null,
      brief = false;

  const new moment(this.text, this.when)
    : luck = Luck.moment,
      act = Act.none,
      then = null,
      brief = false;

  /// [brief] makes it a short nod: once seen, it is as unlikely to come again
  /// soon as any other line.
  const new day(this.text, this.when, {this.brief = false})
    : luck = Luck.day,
      act = Act.none,
      then = null;

  /// `{year}` in it is the year.
  final String text;
  final Luck luck;
  final Act act;

  /// The line it goes straight on to.
  final String? then;
  final bool Function(Moment)? when;
  final bool brief;
}

// The drawings. Each is one stroke of the thread, in thread_letters.dart.
const logo = "◈";

/// The logo jammed into a tangle, for a network that is down.
const tangle = "※";
const bow = "⋈";
const heart = "♥";
const cat = "🐈";
const yarn = "🧶";
const plane = "✈";
const cloth = "▦";
const wave = "≈";
const dots = "⋯";

const home = "loom";
const welcome = "welcome";
const hello = "hey {name}";
const mended = "good as new";

final List<Line> threadLines = [
  // Loom
  const Line("loominous"),
  const Line("loom service"),
  const Line("va va loom"),
  const Line("in full loom"),
  const Line("loom with a view"),
  const Line("loom and behold"),
  const Line("hot off the loom"),
  const Line("works on my loom"),
  const Line("sent from my loom"),
  const Line("loom mates"),
  const Line("hey, loomie"),
  // Knot
  const Line("knot bad"),
  const Line("why knot?"),
  const Line("top knot"),
  const Line("knot today"),
  const Line("knot sorry"),
  const Line("knot a bot"),
  const Line("forget me knot"),
  const Line("i'm a frayed knot"),
  const Line("tie the knot"),
  // Seams and weaving
  const Line("seams legit"),
  const Line("seams great"),
  const Line("weave got this"),
  const Line("weave been here"),
  const Line("all sewn up"),
  // Thread and loops
  const Line("no strings"),
  const Line("100% thread"),
  const Line("oh my thread"),
  const Line("common thread"),
  const Line("one long string"),
  const Line("it's just string"),
  const Line("hanging in there"),
  const Line("loose ends"),
  const Line("looped in"),
  const Line("loop there it is"),
  const Line("now with loops!"),
  const Line("loop de loop"),
  // Spools, twine and wool
  const Line("so spool"),
  const Line("spun fact"),
  const Line("well spun"),
  const Line("spin me a yarn"),
  const Line("twine time"),
  const Line("twine flies"),
  const Line("twine & dine"),
  const Line("yarn good"),
  const Line("bobbin along"),
  const Line("felt cute"),
  const Line("all is wool"),
  const Line("wool hello there"),
  const Line("wool done"),
  // Knitting and stitches
  const Line("knit wit"),
  const Line("knit happens"),
  const Line("knit one!"),
  const Line("tight-knit"),
  const Line("purl jam"),
  const Line("purl up"),
  const Line("in stitches"),
  const Line("stitch please"),
  const Line("take a bow"),
  const Line("bow wow"),
  const Line("it's a tie!"),
  const Line("tie-dye"),
  const Line("tied up rn"),
  const Line("darn cute"),
  const Line("a-hem"),
  // Science
  const Line("string theory", act: Act.hum),
  const Line("knot theory"),
  const Line("quantum tangle"),
  const Line("fabric of reality"),
  const Line("time loop"),
  const Line("feedback loop"),
  const Line("made of math"),
  const Line("warp speed"),
  // Computers
  const Line("infinite loop", act: Act.flow),
  const Line("empty string"),
  const Line("thread safe"),
  const Line("multithreaded"),
  const Line("spaghetti code"),
  const Line("world wide weave"),
  const Line("hello, world"),
  const Line("beep boop"),
  const Line("undefined"),
  const Line("it's a feature"),
  const Line("0 bugs (a lie)"),
  // Real things
  const Line("cat's cradle"),
  const Line("silly string"),
  const Line("string cheese"),
  const Line("string quartet"),
  const Line("strings attached"),
  const Line("pulling strings"),
  const Line("plot thread"),
  const Line("the red string"),
  const Line("dream weaver"),
  const Line("social fabric"),
  const Line("moral fiber"),
  // Films, shows and games
  const Line("darth weaver"),
  const Line("loop skywalker"),
  const Line("obi-wan knotobi"),
  const Line("this is the weave"),
  const Line("knot the droids"),
  const Line("tie hard"),
  const Line("no time to tie"),
  const Line("tie-tanic"),
  const Line("threadpool"),
  const Line("loomception"),
  const Line("mount loom"),
  const Line("lord of the loops"),
  const Line("the big loomowski"),
  const Line("knotting hill"),
  const Line("bobbin hood"),
  const Line("thread pirate"),
  const Line("yer a weaver"),
  const Line("loomos"),
  const Line("yarnia"),
  const Line("loop dreams"),
  const Line("winter is looming"),
  const Line("stranger strings"),
  const Line("game of threads"),
  const Line("loom & order"),
  const Line("twine peaks"),
  const Line("knitflix"),
  const Line("spooler alert"),
  const Line("loom raider"),
  const Line("the yarn is a lie"),
  const Line("gotta knit em all"),
  const Line("loominati"),
  // Friends
  const Line("also try beeper"),
  const Line("also try signal"),
  const Line("also try terraria"),
  const Line("also try yarn"),
  const Line("also try outside"),
  const Line("also try calling"),
  // Texting
  const Line(dots, act: Act.wiggle, then: "hi"),
  const Line("you up?"),
  const Line("k."),
  const Line("brb"),
  const Line("lol"),
  const Line("no new drama"),
  const Line("reply to them"),
  const Line("text your mom"),
  const Line("call your mom"),
  const Line("be nice"),
  const Line("new phone who dis"),
  // Just fun
  const Line("pull me"),
  const Line("pluck me", act: Act.twang),
  const Line("don't pull this"),
  const Line("ta-da!"),
  const Line("honk"),
  const Line("meow"),
  const Line("psst"),
  const Line("hi mom"),
  const Line("touch grass"),
  const Line("go outside"),
  const Line("drink water"),
  const Line("go to sleep", act: Act.nod),
  const Line(":)"),
  const Line("<3"),
  const Line(wave),

  const Line.drawing(bow),
  const Line.drawing(heart),
  const Line.drawing(cat),
  const Line.drawing(yarn, then: home),
  const Line.drawing(plane, then: home),
  const Line.drawing(cloth),

  Line.moment("good morning", (m) => m.at.hour >= 5 && m.at.hour < 11),
  Line.moment("still up?", (m) => m.at.hour < 5),
  Line.moment("night owl", (m) => m.at.hour >= 22 || m.at.hour < 4),
  Line.moment("happy friday", (m) => m.at.weekday == DateTime.friday),
  Line.moment("ugh, monday", (m) => m.at.weekday == DateTime.monday),
  Line.moment("new week!", (m) => m.at.weekday == DateTime.monday),
  Line.moment("welcome back", (m) => m.away.inDays >= 3 && m.away.inDays < 21),
  Line.moment("long time no sew", (m) => m.away.inDays >= 21),
  Line.moment("nice to knit you", (m) => (m.age?.inDays ?? 7) < 7),
  Line.moment("new thread", (m) => m.grown),

  Line.day("auld lang twine", either(on(12, 31), on(1, 1))),
  Line.day("new yarn's eve", on(12, 31)),
  Line.day("happy new year", either(on(12, 31), days(1, 1, 1, 2))),
  Line.day("hello {year}", days(1, 1, 1, 3)),
  Line.day("be my valentwine", on(2, 14)),
  Line.day("leap day!", on(2, 29)),
  Line.day("happy pi day", on(3, 14)),
  Line.day("lucky loops", on(3, 17)),
  Line.day("knot a prank", on(4, 1)),
  const Line.day("hoppy easter", _easter),
  Line.day("may the 4th", on(5, 4)),
  Line.day("happy pride", on(6, 1), brief: true),
  const Line.day("eid mubarak", _eid),
  const Line.day("happy diwali", _diwali),
  Line.day("trick or thread", days(10, 29, 10, 31)),
  Line.day("happy halloween", days(10, 29, 10, 31)),
  Line.day("boo!", days(10, 29, 10, 31)),
  const Line.day("gobble gobble", _thanksgiving),
  const Line.day("happy hanukkah", _hanukkah),
  Line.day("merry knitmas", days(12, 18, 12, 25)),
  Line.day("deck the looms", days(12, 18, 12, 25)),
  Line.day("fa la la la loom", days(12, 18, 12, 25)),
];

/// One day of every year.
bool Function(Moment) on(int month, int day) => days(month, day, month, day);

/// From one day to another of the same year, both included.
bool Function(Moment) days(int month, int day, int toMonth, int toDay) => (m) {
  final int at = m.at.month * 100 + m.at.day;
  return at >= month * 100 + day && at <= toMonth * 100 + toDay;
};

bool Function(Moment) either(
  bool Function(Moment) a,
  bool Function(Moment) b,
) =>
    (m) => a(m) || b(m);

/// Whether [m] is one of [count] days from [first]. By date, so that a change
/// of the clocks does not matter.
bool _from(Moment m, DateTime first, int count) {
  final int n = DateTime.utc(
    m.at.year,
    m.at.month,
    m.at.day,
  ).difference(first).inDays;
  return n >= 0 && n < count;
}

/// Good Friday to Easter Monday, by the Gregorian rule.
bool _easter(Moment m) {
  final int y = m.at.year;
  final int a = y % 19;
  final int b = y ~/ 100;
  final int c = y % 100;
  final int h = (19 * a + b - b ~/ 4 - (b - (b + 8) ~/ 25 + 1) ~/ 3 + 15) % 30;
  final int l = (32 + 2 * (b % 4) + 2 * (c ~/ 4) - h - c % 4) % 7;
  final int n = h + l - 7 * ((a + 11 * h + 22 * l) ~/ 451) + 114;
  return _from(m, DateTime.utc(y, n ~/ 31, n % 31 + 1 - 2), 4);
}

/// The day before the fourth Thursday of November, to the day after.
bool _thanksgiving(Moment m) {
  final november = DateTime.utc(m.at.year, 11);
  final int first = 1 + (DateTime.thursday - november.weekday) % 7;
  return _from(m, DateTime.utc(m.at.year, 11, first + 20), 3);
}

/// Days of other calendars. Past the last year here they do not come up, so
/// this wants more rows by then. Eid can be a day off with the moon.
final Map<int, ({DateTime hanukkah, DateTime diwali, List<DateTime> eid})>
_moon = {
  for (final (int y, int h, int d, List<int> e) in const [
    (2026, 1204, 1108, [320, 527]),
    (2027, 1224, 1029, [309, 516]),
    (2028, 1212, 1017, [226, 505]),
    (2029, 1201, 1105, [214, 424]),
    (2030, 1220, 1026, [204, 413]),
    (2031, 1209, 1114, [124, 402]),
  ])
    y: (
      hanukkah: DateTime.utc(y, h ~/ 100, h % 100),
      diwali: DateTime.utc(y, d ~/ 100, d % 100),
      eid: [for (final x in e) DateTime.utc(y, x ~/ 100, x % 100)],
    ),
};

/// From the first evening until the eighth day is over, also across New Year.
bool _hanukkah(Moment m) => [m.at.year, m.at.year - 1].any((y) {
  final DateTime? first = _moon[y]?.hanukkah;
  return first != null && _from(m, first, 9);
});

/// The day itself, and one on each side.
bool _diwali(Moment m) {
  final DateTime? day = _moon[m.at.year]?.diwali;
  return day != null && _from(m, day.subtract(const Duration(days: 1)), 3);
}

bool _eid(Moment m) =>
    _moon[m.at.year]?.eid.any((first) => _from(m, first, 4)) ?? false;
