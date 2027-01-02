import "dart:async";
import "dart:math" as math;

import "package:go_router/go_router.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../composer/presentation/emoji_panel.dart";
import "../../composer/presentation/mentions.dart";
import "../../media/data/voice_recorder.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "composer_text.dart";
import "mention_pill.dart";
import "network_swipe.dart";

part "chat_controls.g.dart";

/// The controllers more than one part of an open chat uses: a row's Reply
/// focuses the message field, and a send scrolls the timeline.
class ChatControls {
  new(this.text);

  final ComposerText text;
  final scroll = ScrollController();

  /// The sideways swipe between networks, on the Send via label and, while
  /// the box is empty, anywhere on the message bar (#389).
  late final swipe = NetworkSwipe(text.draft);

  final recorder = VoiceRecorder();
  final emojiMenu = MenuController();
  final GlobalKey emojiButton = GlobalKey();

  /// The emoji popover's focus while open, so Esc reaches it first.
  final emojiFocus = FocusNode(debugLabel: "emoji popover");

  /// On a computer: the attach panel as a popover.
  final attachMenu = MenuController();
  final attachFocus = FocusNode(debugLabel: "attach popover");

  /// How much of the timeline's top is under what floats over it.
  double over = 0;

  /// How tall the message bar and all with it is, and the panel in it alone:
  /// as of this frame's layout, so that the timeline laid out after them moves
  /// on the same frame.
  double under = 0;
  double panel = 0;

  /// The panel stands on the keyboard rather than giving way to it.
  bool panelLifted = false;

  /// The whole chat, and its message bar.
  final GlobalKey page = GlobalKey();
  final GlobalKey bar = GlobalKey();

  /// Shows [route] in the address bar.
  void go(Endpoint route) {
    final BuildContext? context = page.currentContext;
    if (context == null) return;
    GoRouter.maybeOf(context)
        ?.go(Uri(pathSegments: ["", "room", route.roomId]).toString());
  }

  /// How far below the timeline's centre there has to stay room to scroll,
  /// so that a reader just above the newest message stays put as the message
  /// bar gets shorter under them, before what they sent is there to fill it.
  /// Null once they scroll.
  double? floor;

  /// Keeps a reader who is not at the newest message where they are, through
  /// what a send takes from under the timeline.
  void hold() {
    if (!scroll.hasClients) return;
    final ScrollPosition p = scroll.position;
    if (p.pixels > p.minScrollExtent + 1) floor = -p.pixels;
  }

  void toBottom(Duration duration) {
    if (!scroll.hasClients) return;
    final double bottom = scroll.position.minScrollExtent;
    if (MediaQuery.disableAnimationsOf(
      scroll.position.context.storageContext,
    )) {
      return scroll.jumpTo(bottom);
    }
    scroll.animateTo(bottom, duration: duration, curve: Curves.easeOut);
  }

  /// Opens the emoji popover beside [at] (a message's React button, in global
  /// coordinates) when given, else above the composer's emoji button.
  void openEmojiMenu(Rect? at) =>
      emojiMenu.open(position: at == null ? null : _besides(at));

  /// The composer gives up focus, so the picker takes it and Esc reaches
  /// the picker before the composer's own Esc.
  void focusEmoji() => _focus(emojiFocus);
  void focusAttach() => _focus(attachFocus);

  static void _focus(FocusNode popover) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (popover.context != null) popover.requestFocus();
      });

  /// Where the emoji popover goes beside [at], relative to the composer's
  /// emoji button that anchors it: the side of [at] with room, top-aligned
  /// with it, or bottom-aligned when that would run off the bottom.
  Offset? _besides(Rect at) {
    final BuildContext? context = emojiButton.currentContext;
    if (context == null) return null;
    final RenderObject? anchor = context.findRenderObject();
    final RenderObject? screen = Overlay.of(context).context.findRenderObject();
    if (anchor is! RenderBox || screen is! RenderBox) return null;
    const edge = 12.0;
    const gap = 4.0;
    const Size s = emojiPopoverSize;
    final Rect area = (Offset.zero & screen.size).deflate(edge);
    final rect = Rect.fromPoints(
      screen.globalToLocal(at.topLeft),
      screen.globalToLocal(at.bottomRight),
    );
    double x = rect.right + gap;
    if (x + s.width > area.right) x = rect.left - gap - s.width;
    double y = rect.top;
    if (y + s.height > area.bottom) y = rect.bottom - s.height;
    final topLeft = Offset(
      x.clamp(area.left, math.max(area.left, area.right - s.width)),
      y.clamp(area.top, math.max(area.top, area.bottom - s.height)),
    );
    return topLeft - screen.globalToLocal(anchor.localToGlobal(Offset.zero));
  }

  void dispose() {
    swipe.dispose();
    text.dispose();
    emojiFocus.dispose();
    attachFocus.dispose();
    scroll.dispose();
    unawaited(recorder.dispose());
  }
}

@Riverpod(dependencies: [chatAdapter])
ChatControls chatControls(Ref ref) {
  final controls = ChatControls(
    ComposerText(
      pill: (m) => MentionPill(
        userId: m.userId,
        label: m.label,
        avatar: m.avatar,
        room: m.userId == roomMention,
      ),
      mentions: () => ref.read(chatAdapterProvider).members,
    ),
  );
  ref.onDispose(controls.dispose);
  return controls;
}
