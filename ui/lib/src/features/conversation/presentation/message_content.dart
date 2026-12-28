import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:html/parser.dart" show parseFragment;
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../composer/data/location.dart";
import "../../media/application/viewable.dart";
import "../../media/presentation/attachment_row.dart";
import "../../media/presentation/link_card.dart";
import "../../networks/chat_adapter.dart";
import "../../people/domain/room_address.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../shares/presentation/share_card.dart";
import "../application/chat.dart";
import "../application/members.dart";
import "../application/message_actions.dart";
import "../domain/verification_code.dart";
import "body_blocks.dart";
import "body_text.dart";
import "bubble_style.dart";
import "chat_visuals.dart" show mentionFill;
import "code_view.dart";
import "expandable_body.dart";
import "join_page.dart";
import "location_card.dart";
import "message_dialogs.dart";
import "message_parts.dart";
import "message_text.dart";
import "open_chat.dart";
import "photo_stack.dart";
import "poll_card.dart";

/// A sticker, or a photo or video without a caption: a bare tile, no bubble
/// (#119, #238). A reply's original sits above it as a pill, so a reply can
/// be a tile too.
bool isTile(Event e) =>
    e.share != null ||
    e.delivery != Delivery.failed &&
        (isSticker(e) || _isPicture(e) && _caption(e) == null);

/// One or more emoji and nothing else but space: flags, keycaps, and emoji
/// with a skin tone or joined into one. A character that is text unless it
/// asks to be an emoji, such as "™", counts only when it asks.
final RegExp _onlyEmoji = () {
  const part = r"\p{Extended_Pictographic}(?:\uFE0F|\p{Emoji_Modifier})?";
  const tags = r"(?:[\u{E0020}-\u{E007E}]+\u{E007F})?";
  const emoji = [
    r"\p{Regional_Indicator}{2}", // 🇨🇦
    r"[0-9#*]\uFE0F?\u20E3", // 1️⃣
    "$part(?:\\u200D$part)+", // 👩‍🚀
    r"\p{Extended_Pictographic}(?:\uFE0F|\p{Emoji_Modifier})", // ❤️ 👍🏽
    // 😀, and 🏴 with the tags that make it Scotland's.
    "(?!\\p{Regional_Indicator})\\p{Emoji_Presentation}(?!\\uFE0E)$tags",
  ];
  return RegExp("^(?:\\s*(?:${emoji.join("|")}))+\\s*\$", unicode: true);
}();

/// A text of only emoji, drawn large and without a bubble. One that failed
/// to send stays large in the error outline.
bool isEmojiOnly(Event e) =>
    e.kind == "text" &&
    e.media == null &&
    e.geo == null &&
    e.poll == null &&
    _onlyEmoji.hasMatch(e.body) &&
    // The HTML is what is drawn, and it may say more than the body.
    (e.html == null || _onlyEmoji.hasMatch(parseFragment(e.html).text ?? ""));

/// A photo or video with something to show for it.
bool _isPicture(Event e) => isViewable(e) && MediaView.isTile(e.media!);

String? _caption(Event e) => switch (e.media?.caption) {
  final String cap? when cap.trim().isNotEmpty => cap,
  _ => null,
};

/// A photo, video or file, which fills its bubble edge to edge. A photo or
/// video goes above its caption, a file below it.
bool isAttachment(Event e) => e.media != null && !isSticker(e) && !isAudio(e);

/// An `m.sticker` with its image; without one it stays its alt text.
bool isSticker(Event e) => e.kind == "sticker" && e.media != null;

/// Plays in its bubble, so its file is saved from the menu.
bool isAudio(Event e) =>
    e.media != null &&
    !isSticker(e) &&
    (e.kind == "audio" || (e.media!.mimetype ?? "").startsWith("audio/"));

/// A web link in a message's text.
typedef MessageLink = ({Uri uri, bool whole, String? shown});

/// The links a text message previews: the first five, each once.
List<MessageLink> messageLinks(Event e, ChatAdapter chat) {
  // A share asks nothing of its link until Open is tapped.
  if (e.share != null ||
      e.media != null ||
      e.geo != null ||
      e.delivery == Delivery.failed ||
      !chat.linkPreviews) {
    return const [];
  }
  final seen = <Uri>{};
  return [
    for (final l in webLinks(e.body))
      // A room is asked about on its own page, and no website knows it.
      if (roomLink(l.uri) == null && seen.add(l.uri)) l,
  ].take(5).toList();
}

/// A bubble's body: its media or text, with the previews of a text's web
/// links under it (#172). A failed message is an outline, so its text takes
/// the error colour.
@Dependencies([currentChat, chatRooms, MessageActions, MessageDialogs])
class MessageContent extends ConsumerWidget {
  const new(
    this.event, {
    required this.links,
    required this.corners,
    required this.onMenu,
    required this.maxWidth,
    this.stack,
    super.key,
  });

  /// The most a share's card may take of the bubble column.
  final double maxWidth;

  /// The message, or the first photo of [stack], which has its caption.
  final Event event;
  final List<MessageLink> links;

  /// The photos sent as this one message, in place of its own.
  final PhotoStack? stack;

  /// The bubble's, for a photo that is its whole message.
  final BorderRadius corners;

  /// A secondary click on the text, at this point.
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final Event e = event;
    final own = e.delivery != Delivery.received;
    final LoomSession session = ref.watch(currentSessionProvider);
    final MessageDialogs dialogs = ref.watch(messageDialogsProvider.notifier);
    final MessageActions actions = ref.watch(messageActionsProvider.notifier);
    final ColorScheme scheme = Theme.of(c).colorScheme;
    Widget selectable(Widget text) =>
        MessageText(onTap: () => dialogs.tap(e), onMenu: onMenu, child: text);
    final Color ink = e.delivery == Delivery.failed
        ? scheme.error
        : own
        ? scheme.onPrimaryContainer
        : receivedInk(c);
    // An emote is an action, in italics; a notice is a bot talking, quieter
    // than a person (#233).
    final TextStyle bodyStyle = switch (e.kind) {
      "emote" => bubbleText(ink).copyWith(fontStyle: FontStyle.italic),
      "notice" when e.delivery != Delivery.failed => bubbleText(
        own ? ink.withValues(alpha: .72) : scheme.onSurfaceVariant,
      ),
      _ when isEmojiOnly(e) => emojiText(ink),
      _ => bubbleText(ink),
    };
    final MediaInfo? media = e.media;
    final String? cap = _caption(e);
    // A photo or video has a viewer; any other file is saved, whether it
    // shows a thumbnail or only its name.
    void open(MediaInfo m) => unawaited(
      isViewable(e) ? dialogs.openLightbox(e) : actions.download(m),
    );
    // A long caption is cut off like a long message (#31).
    Widget caption(String cap) => selectable(
      ExpandableBody(
        [BodyBlock(TextSpan(text: cap, style: bodyStyle))],
        actionColor: own ? ink : scheme.primary,
        key: ValueKey((e.roomId, e.id, "caption")),
      ),
    );
    // The bubble is as wide as the photo, which is never cropped to suit the
    // caption.
    Widget over(Widget photo, Widget text) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [photo, attachmentDivider(ink), text],
    );
    // Asks before it joins anything (#260).
    Future<void> openRoom(RoomLink link) async {
      final RoomChat? to = await chatOfLink(c, session, link);
      if (to != null && c.mounted) openChat(c, to.contact, room: to.room);
    }

    Widget body() => HookConsumer(
      builder: (_, ref, _) {
        // Only a message that mentions someone needs the room's people, for
        // the names and faces on its pills (#239).
        final MentionNames? names = (e.html ?? "").contains("matrix.to/#/")
            ? ref.watch(mentionNamesProvider((session, e.roomId)))
            : null;
        return ExpandableBody(
          useLinkedBody(
            e.body,
            bodyStyle,
            link: own ? ink : scheme.primary,
            html: e.html,
            me: session.userId(),
            mentioned: names,
            fill: e.delivery == Delivery.failed
                ? null
                : own
                ? scheme.primaryContainer
                : e.mentionsMe
                ? mentionFill(scheme)
                : scheme.surfaceContainerHigh,
            onRoom: session is RoomJoiner
                ? (link) => unawaited(openRoom(link))
                : null,
          ),
          actionColor: own ? ink : scheme.primary,
          key: ValueKey((e.roomId, e.id)),
        );
      },
    );
    final VerificationCode? code = codeOf(
      e,
      CodeSource.of(
        direct: ref.watch(chatRoomsProvider.select((r) => r.direct)),
        name: ref.watch(currentChatProvider.select((c) => c.person.name)),
      ),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (e.share case final share?) ...[
          ShareCard(
            e,
            maxWidth: maxWidth,
            corners: corners,
            // A tap on a failed send retries it.
            onOpen: media == null || e.delivery == Delivery.failed
                ? null
                : (card) => unawaited(dialogs.openShare(e, card)),
          ),
          // What the sender wrote with it is a message of its own.
          if (share.words case final words?) ...[
            const SizedBox(height: 2),
            ClipRRect(
              borderRadius: corners,
              child: ColoredBox(
                color: own
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerHigh,
                child: Padding(padding: bubblePadding, child: caption(words)),
              ),
            ),
          ],
        ] else if (media != null && isSticker(e))
          MediaView(media: media, sticker: true, label: e.body)
        else if (media != null && isAudio(e)) ...[
          MediaView(media: media, audio: true, own: own),
          if (cap != null) ...[const SizedBox(height: 6), caption(cap)],
        ] else if (stack case final stack?)
          if (cap == null)
            stack
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaView.tileWidth(c)),
              child: over(
                stack,
                // Off the photos, so the pointer means none of them.
                MouseRegion(
                  onEnter: (_) => stack.aim?.clear(),
                  child: Padding(padding: bubblePadding, child: caption(cap)),
                ),
              ),
            )
        else if (media != null && _isPicture(e))
          if (cap == null)
            MediaView(media: media, corners: corners, onOpen: () => open(media))
          else
            TileSizeBuilder(
              media: media,
              // As wide as a text bubble may always be on a computer.
              most: 480,
              builder: (_, tile, text) => SizedBox(
                width: tile.width,
                child: over(
                  MediaView(
                    media: media,
                    cell: tile,
                    onOpen: () => open(media),
                  ),
                  text!,
                ),
              ),
              child: Padding(padding: bubblePadding, child: caption(cap)),
            )
        else if (media != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: LinkCard.width),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (cap != null) ...[
                  Padding(padding: bubblePadding, child: caption(cap)),
                  attachmentDivider(ink),
                ],
                FileRow(media: media, onOpen: () => open(media)),
              ],
            ),
          )
        else if (parseGeo(e.geo) case final point?)
          LocationCard(point, ink: ink)
        else if (e.poll case final poll?)
          PollCard(
            poll,
            ink: ink,
            accent: own ? ink : scheme.primary,
            // Voting names the poll's event, which a poll still being
            // sent does not have yet.
            onVote: e.eventId == null
                ? null
                : (answers) => unawaited(actions.vote(e, answers)),
          )
        else if (code != null)
          // A sign-in code leads with the code; its message is one tap
          // away under the chevron (#443).
          CodeBody(
            key: ValueKey((e.roomId, e.id, "code")),
            roomId: e.roomId,
            code: code,
            ink: ink,
            full: selectable(body()),
          )
        else
          selectable(body()),
      ],
    );
    if (links.isEmpty) return content;
    return LinkCard(
      links: links,
      ink: own ? scheme.onPrimaryContainer : scheme.onSurface,
      text: content,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(IterableProperty<MessageLink>("links", links))
      ..add(DiagnosticsProperty<BorderRadius>("corners", corners))
      ..add(DoubleProperty("maxWidth", maxWidth))
      ..add(ObjectFlagProperty<ValueChanged<Offset>>.has("onMenu", onMenu));
  }
}
