import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../composer/data/location.dart";
import "../../media/presentation/link_card.dart";
import "../../networks/chat_adapter.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "../application/members.dart";
import "../application/message_actions.dart";
import "../domain/verification_code.dart";
import "body_blocks.dart";
import "body_text.dart";
import "bubble_style.dart";
import "code_view.dart";
import "expandable_body.dart";
import "location_card.dart";
import "message_dialogs.dart";
import "message_parts.dart";
import "message_text.dart";
import "poll_card.dart";

/// A photo, video or sticker: a bare tile, no bubble (#119, #238). A
/// reply's original sits above it as a pill, so a reply can be a tile too.
bool isTile(Event e) =>
    e.delivery != Delivery.failed &&
    e.media != null &&
    (isSticker(e) || MediaView.isTile(e.media!));

/// An `m.sticker` with its image; without one it stays its alt text.
bool isSticker(Event e) => e.kind == "sticker" && e.media != null;

/// Plays in its bubble, so its file is saved from the menu.
bool isAudio(Event e) =>
    e.media != null &&
    (e.kind == "audio" ||
        (e.media!.mimetype ?? "").startsWith("audio/") && !isTile(e));

/// Photos and videos open in the lightbox; other files do not.
bool viewable(MediaInfo? m) =>
    (m?.mimetype ?? "").startsWith("image/") ||
    (m?.mimetype ?? "").startsWith("video/");

/// A web link in a message's text.
typedef MessageLink = ({Uri uri, bool whole, String? shown});

/// The links a text message previews: the first five, each once.
List<MessageLink> messageLinks(Event e, ChatAdapter chat) {
  if (e.media != null ||
      e.geo != null ||
      e.delivery == Delivery.failed ||
      !chat.linkPreviews) {
    return const [];
  }
  final seen = <Uri>{};
  return [
    for (final l in webLinks(e.body))
      if (seen.add(l.uri)) l,
  ].take(5).toList();
}

/// A bubble's body: its media or text, with the previews of a text's web
/// links under it (#172). A failed message is an outline, so its text takes
/// the error colour.
@Dependencies([currentChat, chatRooms, MessageActions, MessageDialogs])
class MessageContent extends ConsumerWidget {
  const new(this.event, {required this.links, required this.onMenu, super.key});
  final Event event;
  final List<MessageLink> links;

  /// A secondary click on the text, at this point.
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final Event e = event;
    final own = e.delivery != Delivery.received;
    final LoomSession session = ref.watch(
      currentChatProvider.select((c) => c.session),
    );
    final MessageDialogs dialogs = ref.watch(messageDialogsProvider.notifier);
    final MessageActions actions = ref.watch(messageActionsProvider.notifier);
    final ColorScheme scheme = Theme.of(c).colorScheme;
    Widget selectable(Widget text) =>
        MessageText(onTap: () => dialogs.tap(e), onMenu: onMenu, child: text);
    final Color ink = e.delivery == Delivery.failed
        ? scheme.error
        : own
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    // An emote is an action, in italics; a notice is a bot talking, quieter
    // than a person (#233).
    final TextStyle bodyStyle = switch (e.kind) {
      "emote" => bubbleText(ink).copyWith(fontStyle: FontStyle.italic),
      "notice" when e.delivery != Delivery.failed => bubbleText(
        own ? ink.withValues(alpha: .72) : scheme.onSurfaceVariant,
      ),
      _ => bubbleText(ink),
    };
    final MediaInfo? media = e.media;
    // A long caption is cut off like a long message (#31).
    Widget caption(String cap) => selectable(
      ExpandableBody(
        [BodyBlock(TextSpan(text: cap, style: bodyStyle))],
        actionColor: own ? ink : scheme.primary,
        key: ValueKey((e.roomId, e.id, "caption")),
      ),
    );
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
            session: session,
            me: session.userId(),
            mentioned: names,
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
      crossAxisAlignment: own && isTile(e)
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (media != null && isSticker(e) && isTile(e))
          MediaView(
            session: session,
            media: media,
            sticker: true,
            label: e.body,
          )
        else if (media != null && isTile(e)) ...[
          MediaView(
            session: session,
            media: media,
            radius: 20,
            onOpen: viewable(media)
                ? () => unawaited(dialogs.openLightbox(e))
                : null,
          ),
          // The caption is its own ordinary bubble under the tile.
          if (media.caption case final cap? when cap.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            TileSizeBuilder(
              session: session,
              media: media,
              builder: (c, tile, child) => Container(
                constraints: BoxConstraints(
                  maxWidth: math.max(220, tile.width),
                ),
                padding: bubblePadding,
                decoration: BoxDecoration(
                  color: own ? sentFill(c) : receivedFill(c),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: child,
              ),
              child: caption(cap),
            ),
          ],
        ] else if (media != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: MediaView(
              session: session,
              media: media,
              audio: e.kind == "audio",
              sticker: isSticker(e),
              label: isSticker(e) ? e.body : null,
              own: own,
              onOpen: viewable(media)
                  ? () => unawaited(dialogs.openLightbox(e))
                  : MediaView.isTile(media)
                  ? null
                  : () => unawaited(
                      ref.read(messageActionsProvider.notifier).download(media),
                    ),
            ),
          ),
          if (media.caption case final cap? when cap.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            caption(cap),
          ],
        ] else if (parseGeo(e.geo) case final point?)
          LocationCard(point, ink: ink)
        else if (e.poll case final poll?)
          PollCard(
            poll,
            ink: ink,
            accent: own ? ink : scheme.primary,
            // Voting names the poll's event, which a poll still being
            // sent does not have yet.
            onVote: actions.chat(e.roomId).readOnly || e.eventId == null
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
      session: session,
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
      ..add(ObjectFlagProperty<ValueChanged<Offset>>.has("onMenu", onMenu));
  }
}
