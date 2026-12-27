import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DoubleProperty,
        FlagProperty,
        StringProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/identity.dart";
import "../../../components/unfold.dart";
import "../../conversation/presentation/bubble_style.dart";
import "../../conversation/presentation/chat_background.dart";
import "../../conversation/presentation/chat_visuals.dart";
import "../../conversation/presentation/network_chips.dart";
import "../../conversation/presentation/timeline_divider.dart";
import "../../session/domain/session.dart";

/// Someone made up, reached on three networks. Nothing here is a real chat:
/// the rooms exist nowhere and nothing is sent.
const samplePerson = Contact(
  id: "onboarding:wren",
  name: "Wren",
  routes: [_signal, _whatsapp, _instagram],
  kind: Kind.chats,
);
const _signal = Endpoint(
  roomId: "onboarding:signal",
  network: Network.signal,
  handle: "",
);
const _whatsapp = Endpoint(
  roomId: "onboarding:whatsapp",
  network: Network.whatsapp,
  handle: "",
);
const _instagram = Endpoint(
  roomId: "onboarding:instagram",
  network: Network.instagram,
  handle: "",
);

/// The last thing [samplePerson] wrote.
const sampleLast = "Me! Be ready at eight";

typedef _Line = ({Endpoint on, bool own, String text});

/// The last answer came on another network than its question, so the two
/// ways of seeing the chat differ at a glance.
const List<_Line> _history = [
  (on: _instagram, own: false, text: "that lake photo!! where is this"),
  (on: _instagram, own: true, text: "Up past the old mill"),
  (on: _whatsapp, own: false, text: "Are we still on for Saturday?"),
  (on: _whatsapp, own: true, text: "Yes! I'll bring the tent"),
  (on: _signal, own: true, text: "Who's driving?"),
  (on: _whatsapp, own: false, text: sampleLast),
];

/// What the sample's send button says, in turn.
const _replies = ["I'll be ready", "Bringing snacks too", "Can't wait"];

/// A chat with [samplePerson] drawn with the app's own chips, bubbles and
/// dividers, which rearranges itself as [combined] changes. The chips and the
/// send button work, within the sample.
class SampleChat extends HookWidget {
  const new({required this.combined, super.key});

  /// One timeline for every network, or one for each.
  final bool combined;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    final ValueNotifier<Endpoint> current = useState(_whatsapp);
    final ValueNotifier<List<_Line>> sent = useState(const []);
    final List<_Line> lines = [..._history, ...sent.value];
    bool shows(_Line l) => combined || l.on == current.value;

    final rows = <Widget>[];
    _Line? above;
    for (final (i, l) in lines.indexed) {
      final _Line? next = i + 1 < lines.length ? lines[i + 1] : null;
      final bool first = above?.on != l.on || above?.own != l.own;
      final bool last = next?.on != l.on || next?.own != l.own;
      final BorderRadius corners = bubbleCornersFor(
        c,
        own: l.own,
        first: first,
        last: last,
      );
      rows.add(
        _Arriving(
          key: ValueKey(i),
          // A message that was just sent opens into place.
          fresh: i >= _history.length,
          open: shows(l),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: l.own
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Unfold(
                  open: combined && above?.on != l.on,
                  child: TimelineDivider(
                    network: (
                      mark: routeMark(c, l.on, 16),
                      label: l.on.network.label,
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(top: first ? 6 : 2),
                  child: messageBubble(
                    c,
                    corners: corners,
                    maxWidth: 260,
                    own: l.own,
                    first: first,
                    last: last,
                    child: Text(
                      l.text,
                      style: bubbleText(
                        l.own ? colors.onPrimaryContainer : receivedInk(c),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      above = l;
    }

    final String network = current.value.network.label;
    // Where the sample is short, the messages are what stays: they are what
    // the choice changes.
    return ChatBackground(
      child: LayoutBuilder(
        builder: (c, box) => Column(
          children: [
            if (box.maxHeight < 230)
              const SizedBox(height: 8)
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    SampleFace(samplePerson.name, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        samplePerson.name,
                        style: type(17, FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              // All of them show, a little smaller where they would not fit.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: NetworkChips(
                  names: const {},
                  routes: samplePerson.routes,
                  current: current.value,
                  typing: const [],
                  unread: const {},
                  onPick: (r) => current.value = r,
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
              ),
            ),
            if (box.maxHeight >= 190)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Container(
                        height: 48,
                        decoration: BoxDecoration(
                          color: colors.surfaceContainer,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 14),
                            routeMark(c, current.value, 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                "Message on $network",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(15, FontWeight.w400, c.muted),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: IconButton.filledTonal(
                        tooltip: "Send a sample on $network",
                        style: IconButton.styleFrom(
                          backgroundColor: colors.primaryContainer,
                          foregroundColor: colors.onPrimaryContainer,
                        ),
                        onPressed: () => sent.value = [
                          ...sent.value,
                          (
                            on: current.value,
                            own: true,
                            text: _replies[sent.value.length % _replies.length],
                          ),
                        ],
                        icon: const Icon(Symbols.send_rounded, fill: 1),
                      ),
                    ),
                  ],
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
    properties.add(
      FlagProperty(
        "combined",
        value: combined,
        ifTrue: "combined",
        ifFalse: "split",
      ),
    );
  }
}

/// A made-up person's picture: an initial, as anyone without a photo has.
class SampleFace extends StatelessWidget {
  const new(this.name, {required this.size, super.key});
  final String name;
  final double size;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: colors.tertiaryContainer,
        child: Text(
          name[0],
          style: type(size * .42, FontWeight.w600, colors.onTertiaryContainer),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("name", name))
      ..add(DoubleProperty("size", size));
  }
}

/// An [Unfold] that opens from nothing when it is [fresh].
class _Arriving extends HookWidget {
  const new({
    required this.fresh,
    required this.open,
    required this.child,
    super.key,
  });
  final bool fresh;
  final bool open;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> arrived = useState(!fresh);
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (c.mounted) arrived.value = true;
      });
      return null;
    }, const []);
    return Unfold(open: open && arrived.value, child: child);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("fresh", value: fresh, ifTrue: "fresh"))
      ..add(FlagProperty("open", value: open, ifTrue: "open"));
  }
}
