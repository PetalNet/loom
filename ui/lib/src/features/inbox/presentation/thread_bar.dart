part of "inbox_page.dart";

/// How tall the thread's bar is, under the status bar.
const _barHeight = 70.0;

/// Where the thread lies in it.
const _base = 58.0;

/// Where Back's arrow is in the search bar, and what the bar says.
const _back = 31.75;
const _hintAt = 60.0;

/// The colour each network has in the thread, as in Loom's splash. One without
/// a colour of its own, or a black one, is gray.
@visibleForTesting
Color strandOf(Network n) => switch (n) {
  Network.matrix => const Color(0xff0dbd8b),
  Network.discord => const Color(0xff7983f5),
  Network.instagram => const Color(0xffe1457f),
  Network.signal => const Color(0xff6f8cf9),
  Network.telegram => const Color(0xff2aabee),
  Network.imessage => const Color(0xff4d84f7),
  Network.chat || Network.voice => const Color(0xff34a853),
  Network.messages => const Color(0xff1a73e8),
  Network.whatsapp => const Color(0xff25d366),
  Network.messenger => const Color(0xffa033ff),
  Network.slack => const Color(0xffe01e5a),
  Network.linkedin => const Color(0xff3b8ae0),
  Network.bluesky => const Color(0xff1185fe),
  Network.groupme => const Color(0xff00aff0),
  Network.line => const Color(0xff06c755),
  Network.wechat => const Color(0xff07c160),
  Network.snapchat => const Color(0xfffffc00),
  Network.teams => const Color(0xff7b83eb),
  Network.tumblr => const Color(0xff4b6a8a),
  Network.viber => const Color(0xff7360f2),
  Network.zulip => const Color(0xff50adff),
  Network.kakaotalk => const Color(0xfffee500),
  Network.steam => const Color(0xff66c0f4),
  Network.reddit => const Color(0xffff4500),
  Network.mattermost => const Color(0xff4a8ae0),
  Network.xmpp => const Color(0xff43a047),
  Network.simplex => const Color(0xff70f0f9),
  Network.zalo => const Color(0xff0068ff),
  Network.tiktok => const Color(0xfffe2c55),
  Network.qq => const Color(0xff12b7f5),
  Network.rocketchat => const Color(0xfff5455c),
  Network.tox => const Color(0xffff9500),
  Network.twilio => const Color(0xfff22f46),
  Network.skype => const Color(0xff00aff0),
  Network.twitter || Network.irc || Network.bridge => const Color(0xff9aa0a6),
};

/// [color] far enough from the page to see as a thin line, light or dark.
Color _legible(Color color, ColorScheme cs) {
  final double ground = cs.surface.computeLuminance();
  double contrast(Color c) {
    final double l = c.computeLuminance();
    return (math.max(l, ground) + .05) / (math.min(l, ground) + .05);
  }

  var out = color;
  for (var i = 1; i <= 10 && contrast(out) < 3; i++) {
    out = Color.lerp(color, cs.onSurface, i / 12)!;
  }
  return out;
}

/// How much of a page shows, and how far to its side it is.
typedef _PagePlace = ({double shown, double shift});

/// A tied thread and what it says.
typedef _Tied = ({ThreadTrack track, ThreadSaying saying});

/// What the thread is to tie, in a bar this wide with this much room for it.
typedef _Asked = ({ThreadSaying saying, double width, double room});

/// Something the thread does once, from `start` on the bar's clock. `x` is
/// where it was touched.
typedef _Play = ({Act act, double start, double length, double x, double size});

/// The Loom thread at the top of the inbox: it underlines the view's name with
/// small loops, ties a word, and ends in a loop round the account's picture.
/// A pull, or the bottom bar, unwinds it into the outline of the search bar.
///
/// It lies over the page and stays while the page under it changes. The page
/// keeps its place with a [_ThreadSpace]. docs/motion.md has how it moves.
@Dependencies([inboxView, InboxFilters])
class _ThreadBar extends ConsumerStatefulWidget {
  const new({
    required this.pull,
    required this.position,
    required this.page,
    required this.fade,
    required this.label,
    required this.stuck,
    required this.onView,
  });
  final _SearchPull pull;

  /// The bottom bar's marker: Search is 0.
  final AnimationController position;

  /// How much of the page shows, and how far to its side it is. The view's
  /// name goes with it. It changes with [position] and [fade].
  final _PagePlace Function() page;
  final Listenable fade;

  /// The name of the view, or of the one Search was opened over.
  final String Function() label;

  /// How far the page has gone under the bar, from 0 to 1.
  final ValueListenable<double> stuck;

  /// Shows another view of Chats.
  final ValueChanged<ChatsView> onView;

  @override
  ConsumerState<_ThreadBar> createState() => _ThreadBarState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<_SearchPull>("pull", pull))
      ..add(DiagnosticsProperty<AnimationController>("position", position))
      ..add(ObjectFlagProperty<_PagePlace Function()>.has("page", page))
      ..add(DiagnosticsProperty<Listenable>("fade", fade))
      ..add(ObjectFlagProperty<String Function()>.has("label", label))
      ..add(DiagnosticsProperty<ValueListenable<double>>("stuck", stuck))
      ..add(ObjectFlagProperty<ValueChanged<ChatsView>>.has("onView", onView));
  }
}

@Dependencies([inboxView, InboxFilters])
class _ThreadBarState extends ConsumerState<_ThreadBar>
    with TickerProviderStateMixin {
  /// Runs one word out and the next one in.
  late final AnimationController _feed = AnimationController(vsync: this);

  /// Blends the colours when the networks or the theme change.
  late final AnimationController _dye = AnimationController(
    vsync: this,
    value: 1,
  );

  /// How tightly a knot is pulled.
  late final AnimationController _tight = AnimationController(vsync: this);

  /// The clock of [_plays], in seconds.
  late final AnimationController _clock = AnimationController.unbounded(
    vsync: this,
  );
  List<_Play> _plays = const [];

  _Tied? _now;
  _Tied? _before;

  /// How far a change of words runs the thread, in points.
  double _far = 0;
  List<Color> _colors = const [];
  List<Color> _oldColors = const [];
  _Asked? _made;
  late _Asked _asked;
  Completer<void>? _done;
  bool _still = false;
  bool _hurried = false;
  bool _due = false;

  bool get _moving =>
      _feed.isAnimating || _tight.isAnimating || _plays.isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.pull
      ..onTouch = _hurry
      ..ready = () =>
          _feed.isAnimating ? (_done ??= Completer<void>()).future : null;
  }

  @override
  void dispose() {
    widget.pull
      ..onTouch = null
      ..ready = null;
    _finish();
    _feed.dispose();
    _dye.dispose();
    _tight.dispose();
    _clock.dispose();
    super.dispose();
  }

  void _finish() {
    _done?.complete();
    _done = null;
  }

  /// [then] once [ticker] has run its course.
  void _after(TickerFuture ticker, VoidCallback then) => unawaited(
    ticker.orCancel.then((_) {
      if (mounted) then();
    }, onError: (_) {}),
  );

  /// A finger on the page: a word that is changing gets out of its way.
  void _hurry() {
    if (!_feed.isAnimating || _hurried) return;
    _run(_feed.duration! * ((1 - _feed.value) / 3));
    _hurried = true;
  }

  void _run(Duration d) {
    _feed.duration = d;
    _after(_feed.animateTo(1, duration: d), () {
      _before = null;
      _finish();
      setState(() {});
      _act();
    });
  }

  /// What the word that has just been tied does, once.
  void _act() {
    final ThreadSaying? saying = _now?.saying;
    if (saying == null || _still) return;
    switch (saying.act) {
      case Act.none || Act.twang:
        if (saying.then != null) _play(Act.none, .9);
      case Act.wiggle:
        _play(Act.wiggle, 2.9);
      case Act.nod:
        _play(Act.nod, 3.4);
      case Act.hum:
        _play(Act.hum, 2.6);
      case Act.flow:
        _play(Act.flow, 2.6);
      case Act.knot:
        _after(
          _tight.animateTo(1, duration: _tightening, curve: Curves.easeInOut),
          () => setState(() {}),
        );
    }
  }

  static const _tightening = Duration(milliseconds: 700);

  void _play(Act act, double length, {double x = 0, double size = 1}) {
    final double start = _plays.isEmpty ? 0 : _clock.value;
    if (_plays.isEmpty) _clock.value = 0;
    _plays = [
      ..._plays,
      (act: act, start: start, length: length, x: x, size: size),
    ];
    final double end = [for (final p in _plays) p.start + p.length]
        .reduce(math.max);
    _after(
      _clock.animateTo(
        end,
        duration: Duration(microseconds: ((end - start) * 1e6).round()),
      ),
      () => setState(() => _plays = const []),
    );
  }

  /// Plucks the thread at [x], as a string pinned at both ends.
  void _pluck(double x) {
    // Three at once are as much as it can be seen to do.
    if (_still || _feed.isAnimating || _plays.length > 2) return;
    ref.read(preferencesProvider.notifier).tick();
    _play(Act.twang, 2, x: x, size: _now?.saying.act == Act.twang ? 1.6 : 1);
  }

  /// Ties what is asked for once nothing else moves the thread.
  void _want(_Asked asked) {
    _asked = asked;
    final bool resized =
        _made != null &&
        (_made!.width != asked.width || _made!.room != asked.room);
    if (_due || _made == asked || _colors.isEmpty || (_moving && !resized)) {
      return;
    }
    _due = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _due = false;
      if (mounted) setState(_tie);
    });
  }

  void _tie() {
    final _Asked asked = _asked;
    final _Asked? made = _made;
    final bool resized =
        made != null && (made.width != asked.width || made.room != asked.room);
    if (made == asked || _colors.isEmpty || (_moving && !resized)) return;
    final bool resting =
        widget.pull.resting &&
        !widget.pull.settling &&
        widget.position.value >= 1;
    // Search has it: the word changes once it is back.
    if (made != null && !resting && !resized && !_still) return;
    // A knot comes loose before it is undone.
    if (_tight.value > 0 && !_still && !resized) {
      _after(
        _tight.animateTo(0, duration: _tightening, curve: Curves.easeInOut),
        () => setState(_tie),
      );
      return;
    }
    final ThreadSaying saying = asked.saying;
    final fresh = ThreadTrack(
      saying.knots.isEmpty
          ? (_still ? saying.then ?? saying.text : saying.text)
          : tangle * saying.knots.length,
      asked.width,
      saying.text.isEmpty && saying.knots.isEmpty ? 188 : asked.room,
    );
    _made = asked;
    // Turned, or Search has it: it is simply there.
    if (_still || made == null && !resting || resized) {
      _before = null;
      _plays = const [];
      _clock.stop();
      _now = (track: fresh, saying: saying);
      _feed.value = 1;
      _tight.value = saying.act == Act.knot ? 1 : 0;
      _finish();
      return;
    }
    final ThreadTrack? old = _now?.track;
    _before = _now;
    _now = (track: fresh, saying: saying);
    _tight.value = 0;
    _far = old == null
        ? fresh.last + 40
        : math.max(old.last + 46, fresh.length + fresh.after(old));
    _feed.value = 0;
    _hurried = false;
    _run(Duration(milliseconds: ((_far / 650).clamp(1.3, 2.8) * 1000).round()));
  }

  /// How far above its place the thread is at [x], from what it is doing.
  double _lift(ThreadTrack t, double x) {
    var up = 0.0;
    for (final _Play p in _plays) {
      final double s = _clock.value - p.start;
      if (s <= 0 || s >= p.length) continue;
      final double left = 1 - s / p.length;
      switch (p.act) {
        case Act.twang:
          final double far = math.sqrt((x - p.x) * (x - p.x) + 196) - 14;
          up -=
              9 *
              p.size *
              t.give(x) *
              math.exp(-3 * s) *
              math.sin(26 * s - far / 22) *
              math.exp(-far / 90) *
              math.min(1, 12 * s) *
              math.min(1, 4 * left);
        case Act.hum:
          up +=
              t.give(x) *
              math.exp(-1.6 * s) *
              math.min(1, 6 * s) *
              math.min(1, 4 * left) *
              (4 * math.sin(12 * math.pi * s) +
                  1.6 *
                      math.sin(24 * math.pi * s) *
                      math.cos(math.pi * (x - t.wordLeft) / 60));
        case Act.nod:
          // Down slowly and up with a start, then down again.
          final double nod = s < 1.5
              ? threadWave(s / 1.1) * (1 - threadWave((s - 1.1) / .4))
              : threadWave((s - 1.5) / 1.1) *
                    (1 - threadWave((s - 2.6) / (p.length - 2.6)));
          up -= 7 * t.give(x) * nod;
        case Act.wiggle:
          final double middle = (t.wordLeft + t.wordRight) / 2;
          for (var k = 0; k < 3; k++) {
            // Three waves, each a third of a beat behind the last loop's.
            final double beat = s / .8 - .2 * k;
            if (beat <= 0 || beat >= 3) continue;
            final double hop = math.sin(math.pi * math.min(1, beat % 1 / .6));
            final double d =
                (x - middle - (k - 1) * dotGap * t.scale) / (7.5 * t.scale);
            up += 6 * hop * hop * math.exp(-d * d);
          }
        case Act.none || Act.flow || Act.knot:
          break;
      }
    }
    return up;
  }

  /// How many times the colours have gone round.
  double get _flowed {
    for (final _Play p in _plays) {
      if (p.act == Act.flow) {
        return threadWave((_clock.value - p.start) / p.length);
      }
    }
    return 0;
  }

  void _recolor(IList<ThreadRow> rows, ColorScheme cs, Duration motion) {
    final LoomSession session = ref.read(currentSessionProvider);
    // Each network, and each mark that is drawn in place of its own.
    final ISet<(Network, String)> marks = ref.watch(
      controlProvider(session).select(
        (controls) => {
          for (final row in rows)
            for (final r in row.contact.routes)
              (
                r.network,
                switch (controls.mark(r.roomId)) {
                  final String app when app.startsWith(appMark) => "",
                  final String mark => mark,
                },
              ),
        }.lock,
      ),
    );
    final Set<Network> networks = {for (final (Network n, _) in marks) n};
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && networks.isNotEmpty) {
        ref.read(threadWordProvider(session).notifier).networks(networks);
      }
    });
    final Set<Color> own = {
      for (final (Network n, String data) in marks)
        (data.isEmpty
                ? null
                : ref
                      .watch(markColorProvider((session: session, data: data)))
                      .value) ??
            strandOf(n),
    };
    // Round the colour wheel, so each blends into the next without mud.
    double hue(Color c) => HSVColor.fromColor(c).hue;
    final List<Color> round = own.toList()
      ..sort((a, b) {
        final int by = hue(a).compareTo(hue(b));
        return by == 0 ? a.toARGB32().compareTo(b.toARGB32()) : by;
      });
    final List<Color> next = [
      for (final color in round) _legible(color, cs),
      // Nothing to blend with but Loom's own.
      if (round.length < 2) _legible(blue, cs),
      if (round.isEmpty) _legible(strandOf(Network.matrix), cs),
    ];
    if (listEquals(next, _colors)) return;
    _oldColors = _colors.isEmpty ? next : _colors;
    _colors = next;
    if (_still || identical(_oldColors, next)) {
      _dye.value = 1;
    } else {
      _dye.value = 0;
      unawaited(
        _dye.animateTo(1, duration: motion).orCancel.catchError((_) {}),
      );
    }
  }

  /// Where a network that is down can be put right.
  void _mend(IList<Network> knots) => unawaited(
    context.openPage<void>(
      knots.every((n) => n == Network.imessage)
          ? settingsPage(initialPage: "networks")
          : bridgeDownPage(),
    ),
  );

  @override
  Widget build(BuildContext c) {
    _still = MediaQuery.disableAnimationsOf(c);
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(c).colorScheme;
    final double inset = MediaQuery.paddingOf(c).top;
    final ThreadSaying? saying = ref.watch(threadWordProvider(session));
    ref.listen(downNetworksProvider(session), (_, down) {
      if (down != null) {
        ref.read(threadWordProvider(session).notifier).torn(down);
      }
    });
    final AsyncValue<IList<ThreadRow>> rows = ref.watch(
      inboxRowsProvider(session),
    );
    if (rows.hasValue) _recolor(rows.requireValue, cs, c.motion);
    final (:bool chats, :ChatsView view, :bool empty) = ref.watch(
      inboxFiltersProvider.select(
        (f) => (chats: f.chats, view: f.view, empty: f.query.isEmpty),
      ),
    );
    final (:bool loaded, :int invites) = ref.watch(
      inboxViewProvider.select(
        (v) => (loaded: v.rooms.hasValue, invites: v.invites),
      ),
    );
    final bool showInvites =
        chats && loaded && view == ChatsView.recent && invites > 0;
    final heads = <String, _Head>{};
    _Head head(String name) => heads[name] ??= _Head.of(c, name);
    // One room for every name, so the word stays put between them. Low
    // priority is much longer, and gets a smaller word of its own.
    final double widest = [
      for (final v in ChatsView.values)
        if (v != ChatsView.low) head(v.label).right,
      head("Channels").right,
      head("Agents").right,
    ].reduce(math.max);
    return LayoutBuilder(
      builder: (c, box) => AnimatedBuilder(
        animation: Listenable.merge([
          widget.pull.at,
          widget.pull.armed,
          widget.position,
          widget.fade,
          widget.stuck,
          _feed,
          _dye,
          _tight,
          _clock,
        ]),
        builder: (c, _) {
          final double width = box.maxWidth;
          final _Head name = head(widget.label());
          // The word keeps off the view's name and the account picture; the
          // invite badge tucks over the chevron so it adds no width.
          final double beside = name.text.width > widest
              ? name.right
              : math.max(widest, name.right);
          final double room =
              2 *
              [94.0, width / 2 - beside - 8, width / 2 - 92].reduce(math.min);
          if (saying != null) {
            // The next of two follows once the first has had its moment.
            final ThreadSaying? shown = _now?.saying;
            final bool on =
                !_moving && !_still && shown == saying && saying.then != null;
            final bool clear = room < 68 && saying.knots.isEmpty;
            _want((
              saying: clear
                  ? (text: "", act: Act.none, then: null, knots: saying.knots)
                  : on || shown?.text == saying.then && _followed == saying
                  ? _follow(saying)
                  : saying,
              width: width,
              room: room,
            ));
          }
          final now = _Pulled.of(widget.pull, widget.position.value);
          final _PagePlace place = now.at == 0
              ? widget.page()
              : (shown: 1, shift: 0);
          return Stack(
            children: [
              if (saying != null && now.at == 0)
                Positioned(
                  top: inset,
                  left: beside,
                  right: 64,
                  height: _barHeight,
                  child: _touch(saying, beside),
                ),
              Positioned(
                top: inset + 10,
                right: 12,
                child: IconButton(
                  tooltip: "Account and Settings",
                  onPressed: () => c.openSettings(settingsPage()),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: Transform.scale(
                    // Inside the loop, and then inside the search bar.
                    scale: (22.8 - 5.8 * threadBend(.8, 1, now.run)) / 23,
                    child: const AccountPhoto(size: 46),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: ThreadPainter._(
                        bar: this,
                        now: now,
                        head: name,
                        cs: cs,
                        inset: inset,
                        page: widget.page(),
                        empty: empty,
                        arrowDrop: showInvites ? 3.5 : 0,
                        ground: headerSurface(
                          c,
                          widget.stuck.value,
                          home: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (showInvites && now.at < .38)
                Positioned(
                  // Centered directly above the lowered chevron on Recent ⌄ so
                  // the badge and chevron form one balanced stack with zero
                  // overlap and zero extra horizontal width.
                  top: inset + 20,
                  left: name.mark - 22 + place.shift,
                  width: 44,
                  child: Center(
                    child: IgnorePointer(
                      ignoring: now.at > 0 || place.shown < 1,
                      child: Opacity(
                        opacity:
                            (place.shown * (1 - threadBend(0, .38, now.at)))
                                .clamp(0.0, 1.0),
                        child: InviteCount(
                          count: invites,
                          compact: true,
                          onTap: () => widget.onView(ChatsView.invites),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// The saying whose `then` shows now.
  ThreadSaying? _followed;
  ThreadSaying _follow(ThreadSaying saying) {
    _followed = saying;
    return (text: saying.then!, act: Act.none, then: null, knots: saying.knots);
  }

  /// A tap plucks the thread, or opens what a knot is about. It lets
  /// everything else through to the page.
  Widget _touch(ThreadSaying saying, double left) {
    final IList<Network> knots = saying.knots;
    if (knots.isEmpty) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTapUp: (e) => _pluck(left + e.localPosition.dx),
      );
    }
    return Semantics(
      button: true,
      label: "${knots.map((n) => n.label).join(" and ")} not connected",
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => _mend(knots),
      ),
    );
  }
}

/// How far the thread is on its way to the search bar: [at] of the way, with
/// [run] of it through, hanging [depth] deep, and how much [hint] of what
/// letting go would do shows.
class _Pulled {
  const new(this.at, this.run, this.depth, this.hint);

  factory of(_SearchPull pull, double position) {
    // The bottom bar takes it there too.
    if (pull.resting && !pull.settling) {
      final double at = (1 - position).clamp(0, 1);
      return _Pulled(at, at, 0, 0);
    }
    final double gone = pull.sprung;
    return _Pulled(
      pull.at.value,
      pull.thread,
      pull.hang * (1 + 18 * gone) * math.exp(-18 * gone),
      threadBend(.58, .9, pull.hang / _SearchPull.deep) *
          (1 - gone / .09).clamp(0, 1),
    );
  }

  final double at;
  final double run;
  final double depth;
  final double hint;
}

/// The view's name and its chevron, which turns into Back's arrow on the way
/// to Search and wipes the name away as it goes.
class _Head {
  new(this.name, this._font, this._scaler, ColorScheme cs)
    : text = _laid(
        name,
        _font.merge(type(20, FontWeight.w500, cs.onSurface)),
        _scaler,
      );

  factory of(BuildContext c, String name) => _Head(
    name,
    // A painter does not get the app's font by itself.
    Theme.of(c).textTheme.bodyLarge!,
    MediaQuery.textScalerOf(c).clamp(maxScaleFactor: 1.2),
    Theme.of(c).colorScheme,
  );

  final String name;
  final TextPainter text;
  final TextStyle _font;
  final TextScaler _scaler;

  static TextPainter _laid(String s, TextStyle style, TextScaler scaler) =>
      TextPainter(
        text: TextSpan(text: s, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();

  /// Other words beside it, in its font.
  TextPainter words(String s, double size, FontWeight weight, Color color) =>
      _laid(s, _font.merge(type(size, weight, color)), _scaler);

  /// Only Chats has views to open.
  bool get opens => name != "Channels" && name != "Agents";

  /// The chevron's middle, and where the name ends, with it if it has one.
  double get mark => text.width + 28.5;
  double get right => opens ? mark + 7 : text.width + 16;
  double get top =>
      45 - text.computeDistanceToActualBaseline(TextBaseline.alphabetic);

  /// The name's button, in the bar.
  double get buttonTop => top + text.height / 2 - HoldPicker.labelHeight / 2;

  void paintName(Canvas canvas, {double opacity = 1}) {
    if (opacity < 1) {
      canvas.saveLayer(
        Rect.fromLTWH(12, top - 4, text.width + 8, text.height + 8),
        Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
      );
    }
    text.paint(canvas, Offset(16, top));
    if (opacity < 1) canvas.restore();
  }

  /// The chevron, [m] of the way to being the arrow. [drop] shifts it down
  /// slightly when an invite pill sits directly above it.
  void paintArrow(
    Canvas canvas,
    ColorScheme cs,
    double m,
    double opacity, {
    double drop = 0,
  }) {
    double mix(double a, double b) => a + (b - a) * m;
    final double k = mix(1, 6.5 / 4.5);
    final double shaft = 14.5 * threadBend(.45, 1, m) / k;
    final path = Path()
      ..moveTo(-4.5, -2.25)
      ..lineTo(0, 2.25)
      ..lineTo(4.5, -2.25);
    if (shaft > 0) {
      path
        ..moveTo(0, 2.25)
        ..lineTo(0, 2.25 - shaft);
    }
    canvas
      ..save()
      ..translate(mix(mark, _back), mix(38.25 + drop, 34))
      ..rotate(m * math.pi / 2)
      ..scale(k)
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = mix(1.8, 2) / k
          ..color = Color.lerp(
            cs.onSurfaceVariant,
            cs.onSurface,
            m,
          )!.withValues(alpha: opacity),
      )
      ..restore();
  }
}

/// Paints the thread, the view's name beside it and what a pull says.
@Dependencies([inboxView, InboxFilters])
class ThreadPainter extends CustomPainter {
  new _({
    required this._bar,
    required this._now,
    required this._head,
    required this._cs,
    required this._inset,
    required this._page,
    required this._empty,
    required this._ground,
    this._arrowDrop = 0,
  });
  final _ThreadBarState _bar;
  final _Pulled _now;
  final _Head _head;
  final ColorScheme _cs;
  final double _inset;
  final _PagePlace _page;
  final Color _ground;
  final bool _empty;
  final double _arrowDrop;

  /// The lines of the last frame, and what they were worked out from.
  @visibleForTesting
  final List<List<Offset>> drawn = [];
  @visibleForTesting
  ({double at, double run, double depth, double hint}) get seen =>
      (at: _now.at, run: _now.run, depth: _now.depth, hint: _now.hint);

  /// How much of the view's name shows, and how far to its side it is.
  @visibleForTesting
  ({double shown, double shift}) get name => _page;

  /// The word that is tied, and whether anything moves it.
  @visibleForTesting
  ThreadTrack? get track => _bar._now?.track;
  @visibleForTesting
  ThreadSaying? get saying => _bar._now?.saying;
  @visibleForTesting
  bool get moving => _bar._moving;
  @visibleForTesting
  bool get feeding => _bar._feed.isAnimating;

  @override
  void paint(Canvas canvas, Size size) {
    drawn.clear();
    canvas.translate(0, _inset);
    final _Tied? tied = _bar._now;
    _paintHead(canvas, tied?.track);
    if (_now.hint > 0) _paintHint(canvas, size.width);
    if (tied == null || tied.track.width != size.width) return;
    final double f = _bar._feed.value;
    if (f == 1) return _paintStrand(canvas, size.width, tied, 0);
    final double fed = _bar._far * f * f * (3 - 2 * f);
    if (_bar._before case final _Tied old when old.track.width == size.width) {
      _paintStrand(canvas, size.width, old, fed);
    }
    _paintStrand(canvas, size.width, tied, fed - _bar._far);
  }

  /// What letting go would do.
  void _paintHint(Canvas canvas, double width) {
    final bool armed = _bar.widget.pull.armed.value;
    final page = _now.run > .5 ? "close" : "search";
    final TextPainter t = _head.words(
      armed ? "Release to $page" : "Pull to $page",
      14,
      FontWeight.w500,
      (armed ? _cs.primary : _cs.onSurfaceVariant).withValues(alpha: _now.hint),
    );
    t.paint(canvas, Offset((width - t.width) / 2, _base + _now.depth + 20));
  }

  void _paintHead(Canvas canvas, ThreadTrack? track) {
    final double m = threadBend(.38, .7, _now.at);
    double mix(double a, double b) => a + (b - a) * m;
    final double x = mix(_head.mark, _back);
    final double k = mix(1, 6.5 / 4.5);
    final double shaft = 14.5 * threadBend(.45, 1, m) / k;
    // Between Chats and Channels it goes with the page, under a finger on the
    // bottom bar too.
    final _PagePlace page = _now.at == 0 ? _page : (shown: 1, shift: 0);
    final double shown = page.shown;
    void part(double from, double to, VoidCallback draw) {
      if (to <= from) return;
      canvas
        ..save()
        ..clipRect(Rect.fromLTRB(from, -_inset, to, _base + 14));
      draw();
      canvas.restore();
    }

    canvas
      ..save()
      ..translate(page.shift, 0);
    if (m < 1) {
      part(
        -page.shift,
        x - 5.5 * k - 1.5,
        () => _head.paintName(canvas, opacity: shown),
      );
    }
    if (m > 0 && _empty) {
      final double from =
          x +
          math.max(5.5 * k, (shaft - 2.25) * math.sin(m * math.pi / 2) * k) +
          3;
      final TextPainter hint = _head.words(
        _searchHint,
        16,
        FontWeight.w400,
        _cs.onSurfaceVariant,
      );
      // It comes in behind the arrow, and clear of the word that is leaving.
      double clear = double.infinity;
      if (track != null) {
        for (int i = (_now.run * track.last).ceil(); i <= track.ringAt; i++) {
          clear = math.min(clear, track.points[i].$1);
        }
      }
      final double end = math.min(
        clear - 3,
        from + (_hintAt + hint.width + 26 - from) * threadBend(0, .85, m),
      );
      part(from, end, () {
        final box = Rect.fromLTRB(from, 0, end, 68);
        final bool whole = m == 1 && end > _hintAt + hint.width + 25;
        if (!whole) canvas.saveLayer(box, Paint());
        hint.paint(canvas, Offset(_hintAt, 34 - hint.height / 2));
        if (whole) return;
        canvas
          ..drawRect(
            box,
            Paint()
              ..blendMode = BlendMode.dstIn
              ..shader = const LinearGradient(
                colors: [Color(0xff000000), Color(0x00000000)],
              ).createShader(Rect.fromLTRB(end - 26, 0, end, 1)),
          )
          ..restore();
      });
    }
    _head.paintArrow(
      canvas,
      _cs,
      m,
      _head.opens ? shown : threadBend(0, .4, m),
      drop: _arrowDrop,
    );
    canvas.restore();
  }

  /// How tight the tangles of [t] are.
  double _pulled(ThreadTrack t) =>
      t == _bar._now?.track ? _bar._tight.value : 0;

  /// Where point [i] of [t] is now: past its end it goes round the search bar.
  Offset _spot(ThreadTrack t, int i, double width) {
    if (i < 0) return Offset(12 + i * threadStep, _base);
    if (i <= t.last) {
      var (double x, double up, _) = t.points[i];
      if (t.rope?.spot(i, _pulled(t)) case (final double to, final double at)) {
        x = to;
        up = at;
      }
      if (t == _bar._now?.track && i < t.ringAt) {
        final double hold = 1 - threadBend(0, .5, _now.at);
        up += _bar._lift(t, x) * hold;
      }
      return Offset(x, _base - up + t.drop(x, _now.depth));
    }
    const double left = 36;
    final double right = width - 36;
    final double side = right - left;
    const double arc = math.pi * threadRadius;
    final double round = 2 * (side + arc);
    final double way = (i - t.last) * threadStep;
    double d = way % round;
    final bool under = d > 2 * arc + side;
    double x;
    double y;
    if (d < arc) {
      x = right + threadRadius * math.sin(d / threadRadius);
      y = _base - threadRadius + threadRadius * math.cos(d / threadRadius);
    } else if ((d -= arc) < side) {
      x = right - d;
      y = _base - 2 * threadRadius;
    } else if ((d -= side) < arc) {
      x = left - threadRadius * math.sin(d / threadRadius);
      y = _base - threadRadius - threadRadius * math.cos(d / threadRadius);
    } else {
      x = left + d - arc;
      y = _base;
    }
    // Its end lies straight until it is on its way.
    final double loose = 1 - threadBend(0, .035, _now.run);
    if (loose > 0) {
      x += (right + way - x) * loose;
      y += (_base - y) * loose;
    }
    if (under) {
      y += _now.depth * t.dip * threadWave((127 - (x - width / 2).abs()) / 76);
    }
    return Offset(x, y);
  }

  void _paintStrand(Canvas canvas, double width, _Tied tied, double fed) {
    final ThreadTrack t = tied.track;
    final double round = 2 * (width - 72 + math.pi * threadRadius);
    final double a = _now.run * t.last + fed;
    final double b =
        t.length +
        _now.run * (round / threadStep + 25 - threadTail) -
        t.taken(_now.depth) +
        fed;
    final at = <Offset>[];
    final id = <int>[];
    Offset between(int i, double f) =>
        Offset.lerp(_spot(t, i, width), _spot(t, i + 1, width), f)!;
    final int first = a.ceil();
    final int end = b.floor();
    if (first > a) {
      id.add(first - 1);
      at.add(between(first - 1, a - first + 1));
    }
    for (var i = first; i <= end; i++) {
      id.add(i);
      at.add(_spot(t, i, width));
    }
    if (b > end) {
      id.add(end + 1);
      at.add(between(end, b - end));
    }
    if (at.length < 2) return;
    drawn.add(at);

    final double tone = threadBend(.72, 1, _now.at);
    final Color Function(int i) color = tied.saying.knots.isEmpty
        ? _networks(t)
        : _knots(t, tied.saying.knots);
    Color hue(int i, double back) {
      Color c = color(i);
      if (tone > 0) c = Color.lerp(c, _cs.outlineVariant, tone)!;
      return back > 0 ? Color.lerp(c, _ground, back)! : c;
    }

    final int tip = id.last;
    double behind(int i) => i < 0 || i > t.last
        ? 0
        : math.max(
            t.behind[i] * ((tip - t.over[i]) / 12).clamp(0, 1),
            .74 * t.points[i].$3,
          );
    // One stroke for the whole edge, then colours inside it: pieces with ends
    // of their own would show as beads.
    final whole = Path()..addPolygon(at, false);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = hue(id[at.length >> 1], 0);
    canvas
      ..saveLayer(whole.getBounds().inflate(3), Paint())
      ..drawPath(whole, pen);
    pen
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.square
      ..blendMode = BlendMode.srcATop;
    void draw(int from, int to, {bool? low, bool top = false}) {
      for (var k = from; k < to;) {
        final double shade = top
            ? 0
            : math.max(behind(id[k]), behind(id[math.min(to, k + 3)]));
        final even = color(id[k]) == color(id[math.min(to, k + 3)]);
        final int n = math.min(to, k + (shade > 0 || !even ? 1 : 3));
        final int mid = id[(k + n) >> 1];
        final bool lies = mid > 0 && mid < t.last && t.points[mid].$3 > .3;
        if (low != null && lies != low) {
          k = n;
          continue;
        }
        final path = Path()..moveTo(at[k].dx, at[k].dy);
        for (int h = k + 1; h <= n; h++) {
          path.lineTo(at[h].dx, at[h].dy);
        }
        canvas.drawPath(path, pen..color = hue(mid, top ? 0 : behind(mid)));
        k = n;
      }
    }

    draw(0, at.length - 1, low: true);
    draw(0, at.length - 1, low: false);
    pen.strokeCap = StrokeCap.butt;
    for (final (int i, int j) in t.crossings) {
      if (i > id.first && j + 7 < tip) {
        draw(j - 5 - id.first, j + 6 - id.first, top: true);
      }
    }
    if (t.rope case final rope?) {
      // What lies below stops short of what goes over it. The gap opens as the
      // thread gets there, and closes as it leaves.
      final int start = id.first;
      for (final (int i, int j) in rope.crossings(_pulled(t))) {
        final double open = math.min(
          ((tip - math.max(i, j) - 5) / 12).clamp(0, 1),
          ((math.min(i, j) - start - 5) / 12).clamp(0, 1),
        );
        if (open == 0) continue;
        Path over(int by) => Path()
          ..addPolygon(at.sublist(j - by - start, j + by + 2 - start), false);
        canvas
          ..drawPath(
            over(2),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4 + 2 * open
              ..blendMode = BlendMode.clear,
          )
          ..drawPath(
            over(4),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4
              ..strokeJoin = StrokeJoin.round
              ..color = hue(j, 0),
          );
      }
    }
    canvas.restore();
  }

  /// The colours of the account's networks, blending along the thread. The
  /// thread is this long without a word, so all of them always show, and stay
  /// where they are when the word changes.
  Color Function(int i) _networks(ThreadTrack t) {
    Color among(List<Color> c, double u) {
      final double v = u * c.length;
      final int n = v.floor() % c.length;
      final double f = v - v.floor();
      return Color.lerp(c[n], c[(n + 1) % c.length], f * f * (3 - 2 * f))!;
    }

    final double lap =
        (t.from + t.last - t.ringAt) * threadStep +
        t.points[t.ringAt].$1 -
        t.points[t.from].$1;
    final double flowed = t == _bar._now?.track ? _bar._flowed : 0;
    return (i) {
      final double u = ((i - t.from) * threadStep / lap - flowed) % 1;
      final Color c = among(_bar._colors, u);
      return _bar._dye.value == 1
          ? c
          : Color.lerp(among(_bar._oldColors, u), c, _bar._dye.value)!;
    };
  }

  /// Each knot in its network's colour, and the thread that leads to it red.
  /// The rest is quiet. The red spreads as the knot is pulled tight.
  Color Function(int i) _knots(ThreadTrack t, IList<Network> knots) {
    final List<Color> colors = [
      for (final n in knots) _legible(strandOf(n), _cs),
    ];
    final Color red = _legible(const Color(0xffff1717), _cs);
    final double tight = _pulled(t);
    final List<(int, int)> at = t.rope!.knots;
    return (i) {
      double off = double.infinity;
      var knot = 0;
      for (final (int k, (int a, int b)) in at.indexed) {
        final double far = math.max(math.max(a - i, i - b), 0) * threadStep;
        if (far < off) {
          off = far;
          knot = k;
        }
      }
      final Color own = colors[knot];
      if (off == 0) return own;
      final Color quiet = _cs.outlineVariant;
      // What will slip out of the knot is still part of it.
      final Color loose = Color.lerp(
        own,
        quiet,
        threadWave(off / threadStep / ThreadRope.slip),
      )!;
      final Color jammed = off < 4
          ? Color.lerp(own, red, threadWave(off / 4))!
          : Color.lerp(red, quiet, threadWave((off - _alarm) / 40))!;
      return Color.lerp(loose, jammed, tight)!;
    };
  }

  /// How far from a knot the thread is red.
  static const _alarm = 64.0;

  // It is only made again for a new frame of the thread.
  @override
  bool shouldRepaint(ThreadPainter oldDelegate) => true;
}

/// Paints the view's name in its button while the button's list is open. On
/// the page itself the bar does, which moves it.
class _NamePainter extends CustomPainter {
  new(this.head, this.cs, {this.arrowDrop = 0});
  final _Head head;
  final ColorScheme cs;
  final double arrowDrop;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(-16, -head.buttonTop);
    head
      ..paintName(canvas)
      ..paintArrow(canvas, cs, 0, 1, drop: arrowDrop);
  }

  @override
  bool shouldRepaint(_NamePainter oldDelegate) =>
      oldDelegate.head.name != head.name ||
      oldDelegate.cs != cs ||
      oldDelegate.arrowDrop != arrowDrop;
}

/// The thread bar's place in the page: what is under it scrolls away there,
/// and the view's name opens the views.
@Dependencies([inboxView, InboxFilters])
class _ThreadSpace extends ConsumerWidget {
  const new({required this.stuck, required this.onView});
  final ValueListenable<double> stuck;
  final ValueChanged<ChatsView> onView;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (:bool chats, :ChatsView view) = ref.watch(
      inboxFiltersProvider.select((f) => (chats: f.chats, view: f.view)),
    );
    final (:bool loaded, :int invites) = ref.watch(
      inboxViewProvider.select(
        (v) => (loaded: v.rooms.hasValue, invites: v.invites),
      ),
    );
    final ColorScheme cs = Theme.of(c).colorScheme;
    final double inset = MediaQuery.paddingOf(c).top;
    final head = _Head.of(c, view.label);
    return ValueListenableBuilder(
      valueListenable: stuck,
      builder: (c, t, child) =>
          ColoredBox(color: headerSurface(c, t, home: true), child: child),
      child: SizedBox(
        height: inset + _barHeight,
        child: Stack(
          children: [
            if (chats && loaded)
              Positioned(
                left: 16,
                top: inset + head.buttonTop,
                child: InboxViewSwitcher(
                  view: view,
                  invites: invites,
                  onPick: onView,
                  painted: SizedBox(
                    width: head.right - 16,
                    height: HoldPicker.labelHeight,
                    child: CustomPaint(
                      painter: _NamePainter(
                        head,
                        cs,
                        arrowDrop: view == ChatsView.recent && invites > 0
                            ? 3.5
                            : 0,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueListenable<double>>("stuck", stuck))
      ..add(ObjectFlagProperty<ValueChanged<ChatsView>>.has("onView", onView));
  }
}
