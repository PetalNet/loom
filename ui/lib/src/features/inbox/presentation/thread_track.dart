import "dart:math" as math;
import "dart:typed_data" show Float32List;

import "../domain/thread_lines.dart";
import "thread_letters.dart";
import "thread_tangle.dart";

/// Where a point of the thread is, how far above the line, and whether it lies
/// behind the rest (1) or not (0).
typedef ThreadPoint = (double x, double up, double under);

/// How far apart the thread's points are, in dp.
const threadStep = 1.2;

/// How many points of loose end follow the loop round the picture.
const threadTail = 20;

/// The radius of the loop round the picture, and of the search bar's ends.
const threadRadius = 24.0;

/// Eased from 0 at [from] to 1 at [to].
double threadBend(double from, double to, double x) {
  final double t = ((x - from) / (to - from)).clamp(0, 1);
  return t < .5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t);
}

/// A smooth rise from 0 to 1.
double threadWave(double t) => (1 - math.cos(math.pi * t.clamp(0, 1))) / 2;

/// A loop above [x], as a string makes one: [rx] and [ry] its radii, [d] half
/// of how far the string gets on meanwhile, and [lean] to one side.
List<ThreadPoint> _loop(
  double x,
  double rx,
  double ry,
  double d, {
  double lean = 0,
  int n = 80,
}) => [
  for (var j = 0; j <= n; j++)
    () {
      final double a = 2 * math.pi * j / n;
      final double h = ry * (1 - math.cos(a));
      return (x - d + 2 * d * j / n + rx * math.sin(a) + lean * h, h, 0.0);
    }(),
];

/// [k] arches side by side, each [w] wide and [h] high, bulging by [b].
List<ThreadPoint> _arches(double x, double w, double h, double b, int k) => [
  for (var j = 0; j <= 60 * k; j++)
    () {
      final double a = 2 * math.pi * j / 60;
      final double e = math.min(1, math.sin(math.pi * j / (60 * k)) * 1.5);
      return (
        x + w * a / (2 * math.pi) - b * e * math.sin(a),
        h / 2 * (1 - math.cos(a)),
        0.0,
      );
    }(),
];

/// A smooth curve through [p], with [k] points for each of its pieces.
List<ThreadPoint> _through(List<(double, double)> p, int k) {
  final List<(double, double)> q = [p.first, ...p, p.last];
  double at(double a, double b, double c, double d, double t) =>
      (2 * b +
          (c - a) * t +
          (2 * a - 5 * b + 4 * c - d) * t * t +
          (3 * b - a - 3 * c + d) * t * t * t) /
      2;
  return [
    for (var i = 1; i < q.length - 2; i++)
      for (var j = 0; j < k; j++)
        (
          at(q[i - 1].$1, q[i].$1, q[i + 1].$1, q[i + 2].$1, j / k),
          at(q[i - 1].$2, q[i].$2, q[i + 1].$2, q[i + 2].$2, j / k),
          0,
        ),
    (p.last.$1, p.last.$2, 0),
  ];
}

/// Part of an ellipse about ([x], [y]), from one angle to another in degrees,
/// turned by [turn].
List<ThreadPoint> _arc(
  double x,
  double y,
  double rx,
  double ry,
  double from,
  double to, {
  double turn = 0,
}) {
  final int n = ((to - from).abs() / 8).ceil();
  final double c = math.cos(turn * math.pi / 180);
  final double s = math.sin(turn * math.pi / 180);
  return [
    for (var i = 0; i <= n; i++)
      () {
        final double z = (from + (to - from) * i / n) * math.pi / 180;
        final double a = rx * math.cos(z);
        final double b = ry * math.sin(z);
        return (x + a * c - b * s, y + a * s + b * c, 0.0);
      }(),
  ];
}

/// Straight lines, arcs (O) and ways back over the last strokes (<). A point
/// marked ~ lies behind the rest.
List<ThreadPoint> _strokes(String s) {
  final l = <List<ThreadPoint>>[];
  for (final String k in s.split(" ")) {
    if (k.startsWith("<")) {
      final int n = int.parse(k.substring(1));
      final int e = l.length - 1;
      for (var i = 0; i < n; i++) {
        l.add(l[e - i].reversed.toList());
      }
      l.add([l[e - n].last]);
    } else if (k.startsWith("O")) {
      final [double x, double y, double rx, double ry, double from, double to] =
          [for (final v in k.substring(1).split(",")) double.parse(v)];
      l.add(_arc(x, y, rx, ry, from, to));
    } else {
      final bool under = k.endsWith("~");
      final [String x, String y] = (under ? k.substring(0, k.length - 1) : k)
          .split(",");
      l.add([(double.parse(x), double.parse(y), under ? 1 : 0)]);
    }
  }
  return [for (final part in l) ...part];
}

/// How wide the tangle is, with what leads to it.
const _tangleWide = 96.0;

/// The tangle as it is in one of [tangleFrames].
List<ThreadPoint> _tangled(int frame) {
  final List<int> f = tangleFrames[frame];
  return [
    for (var i = 0; i < f.length; i += 3)
      (_tangleWide / 2 + f[i] / 10, f[i + 1] / 10, 0),
  ];
}

/// How wide it is, its stroke, and whether its crossings stay plain, as they
/// do in letters that go over themselves.
typedef _Glyph = (double wide, List<ThreadPoint> stroke, bool plain);

_Glyph _glyph(String c) {
  switch (c) {
    case "o":
      return (25, _loop(12.5, 9, 9, 3.6), false);
    case "m":
      return (48, _arches(2, 20, 18, 8.5, 2), false);
    case "n":
      return (27, _arches(2.5, 20, 18, 3, 1), false);
    case logo:
      return (
        60,
        _through([
          for (final (double x, double y) in logoThread)
            (30 + x * 52, (.372 - y) * 52),
        ], 6),
        false,
      );
    case tangle:
      return (_tangleWide, _tangled(tangleFrames.length - 1), true);
    case dots:
      return (
        3 * dotGap,
        [
          for (var i = 0; i < 3; i++)
            ..._loop(dotGap * (i + .5), 4.6, 4.6, 1.8, n: 48),
        ],
        false,
      );
    case wave:
      return (
        90,
        [
          for (var i = 0; i <= 180; i++)
            (i / 2, 6.5 * (1 - math.cos(i * math.pi / 18)), 0),
        ],
        false,
      );
    case heart:
      return (
        48,
        _through(const [
          (0, 0), (9, .4), (17, 2.6), (26, 8.5), (35, 17), (38, 24.5), //
          (34.5, 30.5), (29, 30.5), (24, 24.5), (19, 30.5), (13.5, 30.5), //
          (10, 24.5), (13, 17), (22, 8.5), (31, 2.6), (39, .4), (48, 0),
        ], 10),
        false,
      );
    case cat:
      // Seen from behind: round its back, both ears, and out by the tail.
      return (
        62,
        _through(const [
          (0, 0),
          (10, 0),
          (22, 0),
          (30, .6),
          (34, 5),
          (34, 11),
          (30.5, 16.5), //
          (30.5, 20), (32, 25), (32, 32.5), (27.5, 28.6), (22, 28.2), //
          (16.5, 28.6), (12, 32.5), (12, 25), (13.5, 20), (13.5, 16.5), //
          (10, 11), (10, 5), (14, .6), (22, 0), (34, 0), (43, 2), (48.5, 8), //
          (48, 15), (44, 17.5), (41, 14.5), (43, 9.5), (49, 3), (55, .4), //
          (62, 0),
        ], 10),
        true,
      );
    case yarn:
      return (
        44,
        [
          (0, 0, 0),
          ..._arc(22, 16, 16, 16, -90, 40),
          ..._arc(22, 16, 16, 7, 0, 360, turn: 40),
          ..._arc(22, 16, 16, 16, 40, 140),
          ..._arc(22, 16, 16, 7, 0, 360, turn: 140),
          ..._arc(22, 16, 16, 16, 140, 270),
          (44, 0, 0),
        ],
        true,
      );
    case plane:
      return (
        74,
        [
          ..._through(const [
            (0, 0), (8, 0), (17, 2.5), (21, 9), (17, 14), (12, 10.5), //
            (15, 4), (24, 3), (32, 8), (39, 16),
          ], 10),
          (27, 21, 0),
          (62, 31, 0),
          (39, 16, 0),
          (45, 6, 0),
          (62, 31, 0),
          (53, 7, 0),
          (45, 11.5, 0),
          (53, 7, 0),
          ..._through(const [(53, 7), (56, 2.4), (62, .4), (74, 0)], 10),
        ],
        true,
      );
    case cloth:
      return (
        56,
        [
          (0, 0, 0),
          (9, 0, 0),
          (9, 34, 0),
          (9, 29, 0),
          for (var i = 0; i < 5; i++) ...[
            (i.isEven ? 47 : 9, 29 - 5.5 * i, 0),
            if (i < 4) (i.isEven ? 47 : 9, 23.5 - 5.5 * i, 0),
          ],
          (47, 34, 0),
          (47, 0, 0),
          (56, 0, 0),
        ],
        true,
      );
  }
  final (double w, String p, int kind) = threadLetters[c]!;
  if (kind == 1) return (w, _strokes(p), true);
  return (
    w,
    _through([
      for (final q in p.split(" "))
        if (q.split(",") case [final String x, final String y])
          (double.parse(x), double.parse(y)),
    ], 10),
    kind != 0,
  );
}

/// How far apart the three typing loops are.
const dotGap = 17.0;

const _drawn = "omn$logo$tangle$wave$dots$heart$cat$yarn$plane$cloth";

/// Whether the thread can tie every character of [s].
bool canTie(String s) => s.runes.every((r) {
  final c = String.fromCharCode(r);
  return _drawn.contains(c) || threadLetters.containsKey(c);
});

double _length(ThreadPoint a, ThreadPoint b) {
  final double x = b.$1 - a.$1;
  final double y = b.$2 - a.$2;
  return math.sqrt(x * x + y * y);
}

/// [p] again in points [threadStep] apart, softened [soft] times.
List<ThreadPoint> _even(List<ThreadPoint> p, [int soft = 0]) {
  final far = <double>[0];
  for (var i = 1; i < p.length; i++) {
    far.add(far.last + _length(p[i - 1], p[i]));
  }
  final int n = (far.last / threadStep).round();
  var o = <ThreadPoint>[];
  var j = 0;
  for (var i = 0; i <= n; i++) {
    final double s = far.last * i / n;
    while (j < far.length - 2 && far[j + 1] < s) {
      j++;
    }
    final double t = (s - far[j]) / math.max(1e-6, far[j + 1] - far[j]);
    final (double x, double y, double u) = p[j];
    final (double x2, double y2, double u2) = p[j + 1];
    o.add((x + (x2 - x) * t, y + (y2 - y) * t, u + (u2 - u) * t));
  }
  for (var k = 0; k < soft; k++) {
    o = [
      for (final (int i, ThreadPoint q) in o.indexed)
        if (i == 0 || i == n)
          q
        else
          () {
            var x = 0.0;
            var y = 0.0;
            for (var d = -3; d <= 3; d++) {
              final ThreadPoint r = o[(i + d).clamp(0, n)];
              x += r.$1;
              y += r.$2;
            }
            return (x / 7, y / 7, q.$3);
          }(),
    ];
  }
  return o;
}

/// One tied thread: where each of its points is in a bar [width] wide. From
/// the left, small loops that underline the view's name, the word, and a loop
/// round the picture.
class ThreadTrack {
  new(String text, this.width, double room) {
    final double end = width - 36;
    var shrink = 1.0;
    double mid = width / 2;
    final List<_Glyph>? read = text == home
        ? null
        : [for (final r in text.runes) _glyph(String.fromCharCode(r))];
    var busy = <(double, double)>[];
    List<ThreadPoint> script([List<_Glyph>? other]) {
      busy = [];
      if (read == null) {
        return [
          for (final (double x, double up, double u) in [
            ..._loop(-44, 5.2, 16.5, 4.6, lean: .2),
            ..._loop(-20, 9, 9, 3.6),
            ..._loop(5, 9, 9, 3.6),
            ..._arches(18, 20, 18, 8.5, 2),
          ])
            (mid + x * shrink, up * shrink, u),
        ];
      }
      var x = 0.0;
      final o = <ThreadPoint>[];
      for (final (double w, List<ThreadPoint> p, bool plain) in other ?? read) {
        for (final (double a, double up, double u) in p) {
          o.add((x + a, up, u));
        }
        if (plain) busy.add((x - 1, x + w + 1));
        x += w;
      }
      double at(double z) => mid + (z - x / 2) * shrink;
      busy = [for (final (double a, double b) in busy) (at(a), at(b))];
      return [
        for (final (double a, double up, double u) in o)
          (at(a), up * shrink, u),
      ];
    }

    List<ThreadPoint> line() =>
        _even([(_left, 0, 0), ...script(), (end, 0, 0)]);
    final int knots = text.startsWith(tangle) ? text.length : 0;
    (double, double) box() {
      double a = double.infinity;
      double b = -double.infinity;
      for (final (double x, double up, _) in line()) {
        if (up.abs() <= 1.5) continue;
        a = math.min(a, x);
        b = math.max(b, x);
      }
      return a.isFinite ? (a, b) : (width / 2, width / 2);
    }

    var (double a, double b) = box();
    final double wide = math.max(1, b - a);
    shrink = math.min(1, math.max(0, room) / wide);
    // Too small to read well: a long line goes on into the space before the
    // picture. Every other word is in the middle.
    final double spare = shrink < _small
        ? math.min(
            _small * wide - room,
            math.max(0, width / 2 - room / 2 - 26 - _tail),
          )
        : 0;
    shrink = math.min(1, math.max(1, room + spare) / wide);
    for (var i = 0; i < 2; i++) {
      (a, b) = box();
      mid += (width + spare) / 2 - (a + b) / 2;
    }
    (a, b) = box();
    wordLeft = a;
    wordRight = b;
    scale = shrink;
    dipEnd = math.max(b + 2, width - 142);
    _dipOut = width - _tail - dipEnd;
    dipStart = a + 4;
    dip = math.min(
      1,
      math.pow(math.max(0, math.min(dipStart - pinned, _dipOut)), 2) /
          44 /
          _deep,
    );
    List<ThreadPoint> word;
    if (knots == 0) {
      word = line();
    } else {
      // Every point keeps where on the rope it is.
      word = _even([
        for (final (int i, ThreadPoint q) in [
          (_left, 0.0, 0.0),
          ...script(),
          (end, 0.0, 0.0),
        ].indexed)
          (q.$1, q.$2, i.toDouble()),
      ]);
    }
    final int soft = knots > 0
        ? 0
        : ((busy.isEmpty ? 9 : 5) * shrink * shrink).round();
    for (var n = 0; n < soft; n++) {
      final w = word;
      word = [
        for (final (int i, ThreadPoint q) in w.indexed)
          if (i == 0 || i == w.length - 1)
            q
          else
            (
              (w[i - 1].$1 + 2 * q.$1 + w[i + 1].$1) / 4,
              (w[i - 1].$2 + 2 * q.$2 + w[i + 1].$2) / 4,
              q.$3,
            ),
      ];
    }
    if (knots == 0) word = _even(word);
    final List<ThreadPoint> ring = _even([
      for (var j = 0; j <= 180; j++)
        (
          end + threadRadius * math.sin(math.pi * j / 90),
          threadRadius - threadRadius * math.cos(math.pi * j / 90),
          0,
        ),
    ]);
    if (knots > 0) {
      rope = ThreadRope._(
        [
          for (var f = 0; f < tangleFrames.length; f++)
            [
              (_left, 0, 0),
              ...script(List.filled(knots, (_tangleWide, _tangled(f), false))),
              (end, 0, 0),
            ],
        ],
        [for (final q in word) q.$3],
        _baby.length - 1,
        knots,
      );
      word = [for (final (double x, double up, _) in word) (x, up, 0)];
    }
    points = [..._baby, ...word.skip(1), ...ring.skip(1)];
    from = _baby.length - 1;
    ringAt = from + word.length - 1;
    last = points.length - 1;
    behind = Float32List(points.length);
    over = Float32List(points.length);
    if (rope == null) _cross(busy);
  }

  /// Where the small loops end, and where a pull starts to bend the thread:
  /// everything left of it stays perfectly still.
  static const double _left = 92;
  static const double pinned = 95;

  /// How far from the right it lies still again, before the picture.
  static const double _tail = 62;

  /// A line that would be smaller than this gets more room.
  static const _small = .62;

  /// The deepest a pull takes it, in dp.
  static const double _deep = 30;
  static final List<ThreadPoint> _baby = _even([
    (12, 0, 0),
    for (var i = 0; i < 7; i++) ..._loop(22 + 10.2 * i, 3.9, 3.5, 1.8, n: 48),
    (_left, 0, 0),
  ], 1);

  final double width;
  late final List<ThreadPoint> points;

  /// The tangles in it, if it has any.
  ThreadRope? rope;

  /// The first point of the word, of the loop round the picture, and the last.
  late final int from;
  late final int ringAt;
  late final int last;

  /// Where the word starts and ends, and how much smaller it is to fit.
  late final double wordLeft;
  late final double wordRight;
  late final double scale;

  /// A pull bends the thread down from [pinned] to [dipStart], and back up
  /// from [dipEnd]. A word near the left has less room to, by [dip].
  late final double dipStart;
  late final double dipEnd;
  late final double dip;
  late final double _dipOut;

  /// Where it goes over itself, and how far behind each point then is once
  /// the point [over] it is there.
  final List<(int, int)> crossings = [];
  late final Float32List behind;
  late final Float32List over;
  double get length => last + threadTail.toDouble();

  void _cross(List<(double, double)> busy) {
    for (int i = from; i < last; i++) {
      final (double a, double b, _) = points[i];
      final (double c, double d, _) = points[i + 1];
      if (busy.any((z) => a > z.$1 && a < z.$2)) continue;
      for (int j = i + 32; j < last; j++) {
        final (double e, double h, _) = points[j];
        if ((a - e).abs() > 3 || (b - h).abs() > 3) continue;
        final (double k, double l, _) = points[j + 1];
        final double turn = (c - a) * (l - h) - (d - b) * (k - e);
        final double size =
            _length(points[i], points[i + 1]) *
            _length(points[j], points[j + 1]);
        // Side by side is not across.
        if (turn.abs() <= .3 * size) continue;
        final double t = ((e - a) * (l - h) - (h - b) * (k - e)) / turn;
        final double u = ((e - a) * (d - b) - (h - b) * (c - a)) / turn;
        if (t < 0 || t >= 1 || u < 0 || u >= 1) continue;
        if (crossings.any((x) => (x.$1 - i).abs() < 6)) continue;
        crossings.add((i, j));
      }
    }
    for (final (int i, int j) in crossings) {
      for (
        int k = math.max(0, i - 12);
        k < math.min(points.length, i + 13);
        k++
      ) {
        over[k] = j.toDouble();
        behind[k] = math.max(
          behind[k],
          .62 * math.exp(-math.pow((k - i - .5) / 4.2, 2)),
        );
      }
    }
  }

  /// How far [x] hangs under a pull [depth] deep.
  double drop(double x, double depth) =>
      depth *
      dip *
      threadWave(
        math.min(
          (x - pinned) / (dipStart - pinned),
          (dipEnd + _dipOut - x) / _dipOut,
        ),
      );

  /// How much a pinned string gives at [x]: nothing at its ends.
  double give(double x) => math.sin(
    math.pi * ((x - pinned) / (dipEnd + _dipOut - pinned)).clamp(0, 1),
  );

  /// How much of the loose end a hanging thread takes up, in points.
  double taken(double depth) {
    if (depth == 0) return 0;
    var s = 0.0;
    for (double x = pinned; x < dipEnd + _dipOut; x += 2) {
      final double d = drop(x + 2, depth) - drop(x, depth);
      s += math.sqrt(4 + d * d) - 2;
    }
    return math.min(threadTail - 2, s / threadStep);
  }

  /// How long a new word waits so it never catches the one that leaves.
  double after(ThreadTrack old) {
    var x = -1e9;
    var o = 0;
    var m = 0;
    for (var n = 0; n <= ringAt; n++) {
      x = math.max(x, points[n].$1);
      for (int i = old.ringAt; i > o; i--) {
        if (old.points[i].$1 < x + 10) {
          o = i;
          break;
        }
      }
      m = math.max(m, o - n);
    }
    return m + 24;
  }
}

/// A thread with tangles in it: where it is while they are pulled tight.
class ThreadRope {
  new _(this._frames, this._at, this.from, int knots)
    : knots = [
        for (var k = 0; k < knots; k++)
          (
            _first(_at, 1 + k * _each + tangleKnot.$1) + from,
            _first(_at, 1 + k * _each + tangleKnot.$2) + from,
          ),
      ];

  static int _first(List<double> at, double place) =>
      at.indexWhere((a) => a >= place);
  static final int _each = tangleFrames.first.length ~/ 3;

  final List<List<ThreadPoint>> _frames;

  /// Where on the rope each point is.
  final List<double> _at;

  /// The thread's first point that is in it.
  final int from;

  /// The first and last point of each knot.
  final List<(int, int)> knots;

  /// How far it slips out of a knot at each side, in points.
  static const slip = 20;

  double _tight = -1;
  List<ThreadPoint> _pose = const [];
  List<(int, int)> _crossings = const [];

  /// Where point [i] is while it is pulled this [tight], from 0 to 1. Null
  /// for one that is not in it.
  (double, double)? spot(int i, double tight) {
    if (i < from || i >= from + _at.length) return null;
    _pull(tight);
    final (double x, double up, _) = _pose[i - from];
    return (x, up);
  }

  /// Where it goes over itself: the point below and the one above.
  List<(int, int)> crossings(double tight) {
    _pull(tight);
    return _crossings;
  }

  void _pull(double tight) {
    if (tight == _tight) return;
    _tight = tight;
    final double frame = tight * (_frames.length - 1);
    final int f = math.min(frame.floor(), _frames.length - 2);
    ThreadPoint mix(ThreadPoint a, ThreadPoint b, double t) => (
      a.$1 + (b.$1 - a.$1) * t,
      a.$2 + (b.$2 - a.$2) * t,
      a.$3 + (b.$3 - a.$3) * t,
    );
    ThreadPoint on(List<ThreadPoint> line, double at) {
      final int i = math.min(at.floor(), line.length - 2);
      return mix(line[i], line[i + 1], at - i);
    }

    _pose = [
      for (final at in _at)
        mix(on(_frames[f], at), on(_frames[f + 1], at), frame - f),
    ];
    double front(int i) {
      final double at = _at[i] - 1;
      final int knot = at ~/ _each;
      final int point = (at - knot * _each).round().clamp(0, _each - 1);
      final int a = tangleFrames[f][point * 3 + 2];
      return a + (tangleFrames[f + 1][point * 3 + 2] - a) * (frame - f);
    }

    final found = <(int, int)>[];
    for (final (int first, int last) in knots) {
      final int a = first - from - 6;
      final int b = last - from + 6;
      for (var i = a; i < b; i++) {
        final (double x, double y, _) = _pose[i];
        final (double x2, double y2, _) = _pose[i + 1];
        for (int j = i + 5; j < b; j++) {
          final (double u, double v, _) = _pose[j];
          if ((x - u).abs() > 3 || (y - v).abs() > 3) continue;
          final (double u2, double v2, _) = _pose[j + 1];
          final double turn = (x2 - x) * (v2 - v) - (y2 - y) * (u2 - u);
          if (turn.abs() < 1e-6) continue;
          final double s = ((u - x) * (v2 - v) - (v - y) * (u2 - u)) / turn;
          final double t = ((u - x) * (y2 - y) - (v - y) * (x2 - x)) / turn;
          if (s < 0 || s >= 1 || t < 0 || t >= 1) continue;
          found.add(front(i) > front(j) ? (j, i) : (i, j));
        }
      }
    }
    // The nearest is drawn last.
    found.sort((a, b) => front(a.$2).compareTo(front(b.$2)));
    _crossings = [for (final (int i, int j) in found) (i + from, j + from)];
  }
}
