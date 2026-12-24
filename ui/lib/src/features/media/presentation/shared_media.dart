import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/screens.dart" show openLightbox;
import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/photo.dart";
import "../../../shared/clock.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/domain/sender_label.dart";
import "../../conversation/presentation/message_parts.dart";
import "../../networks/registry.dart" show unifiedRoomsProvider;
import "../../people/application/people.dart";
import "../../people/presentation/contact_backdrop.dart";
import "../../session/domain/session.dart";

bool _isVideo(MediaInfo m) => (m.mimetype ?? "").startsWith("video/");

/// The photos and videos among [timeline]'s messages, newest first: what the
/// shared media page shows, and what the contact page's Media card counts.
List<Event> sharedMedia(Iterable<Event>? timeline) => [
  for (final e in timeline?.toList().reversed ?? const <Event>[])
    // A sticker is not a shared photo.
    if (e.kind != "sticker")
      if (e.media case final m?
          when (m.mimetype ?? "").startsWith("image/") || _isVideo(m))
        e,
];

/// "2 photos · 1 video", leaving out a kind there is none of.
String _summary(int photos, int videos) => [
  if (photos == 1) "1 photo" else if (photos > 1) "$photos photos",
  if (videos == 1) "1 video" else if (videos > 1) "$videos videos",
].join(" · ");

/// A chat's photos and videos as a photo library lays them out (#407): edge
/// to edge square tiles with hairline gaps, newest first, under the day they
/// were sent. A tile opens the chat's own viewer.
class SharedMediaPage extends ConsumerWidget {
  const new(this.person, this.session, {super.key});
  final Contact person;
  final LoomSession session;

  static const _grid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 140,
    crossAxisSpacing: 3,
    mainAxisSpacing: 3,
  );

  Future<void> _open(
    BuildContext c,
    WidgetRef ref,
    List<Event> newest,
    Event at,
  ) {
    final List<RoomSummary>? rooms = ref
        .read(unifiedRoomsProvider(session))
        .value
        ?.unlock;
    final bool group = person.routes.any(
      (r) => rooms?.any((x) => x.id == r.roomId && !x.isDirect) ?? false,
    );
    String name(Event e) => group ? eventSenderLabel(e) : person.name;
    return openLightbox(
      c,
      session: session,
      // The viewer runs oldest first, as the chat does.
      items: newest.reversed.toList(),
      at: at,
      sender: (e) => e.delivery == Delivery.received ? name(e) : "You",
      avatar: (e) => e.delivery != Delivery.received
          ? AccountPhoto(session: session, size: 32)
          : group
          ? ClipOval(
              child: MatrixPhoto(
                session: session,
                source: e.senderAvatar,
                size: 32,
                fallback: Face(name(e), size: 32),
              ),
            )
          : Avatar(person, size: 32, badges: false),
      network: (e) => person.routes
          .firstWhere(
            (r) => r.roomId == e.roomId,
            orElse: () => person.routes.first,
          )
          .network,
      // Replying and reacting need the chat's composer, so they are left
      // out here: no onReply or onReact.
      reacts: (_) => false,
      replies: (_) => false,
    );
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final List<MapEntry<String, String>>? photos = ref
        .watch(sharedPhotosProvider(person.id))
        ?.entries
        .toList();
    // Preview data is asset-backed. Live chats already have decrypted
    // media references in the loaded portion of their merged timeline.
    final AsyncValue<IList<Event>>? timeline = photos == null
        ? ref.watch(mergedConversationProvider(session, person.id))
        : null;
    final List<Event> live = sharedMedia(timeline?.value?.unlockView);
    final int videos = live.where((e) => _isVideo(e.media!)).length;
    final int count = photos?.length ?? live.length;
    // Day headers say "Today" and "Yesterday": they change at midnight.
    final DateTime now = ref.watch(nowProvider(Tick.day));

    // Newest first, so each day's tiles are already together.
    final days = <(DateTime, List<Event>)>[];
    for (final e in live) {
      final DateTime t = e.time.toLocal();
      final day = DateTime(t.year, t.month, t.day);
      if (days.isEmpty || days.last.$1 != day) days.add((day, []));
      days.last.$2.add(e);
    }

    final Widget body;
    if (count == 0) {
      body = Center(
        child: timeline?.isLoading == true
            ? const CircularProgressIndicator()
            : _Empty(
                title: timeline?.hasError == true
                    ? "Couldn’t load shared media"
                    : "No photos or videos",
                detail: timeline?.hasError == true
                    ? null
                    : photos == null
                    ? "Photos and videos from this chat’s loaded messages "
                          "show up here."
                    : "Photos and videos you share show up here.",
              ),
      );
    } else {
      body = CustomScrollView(
        slivers: [
          if (photos != null)
            SliverGrid.builder(
              gridDelegate: _grid,
              itemCount: photos.length,
              itemBuilder: (c, i) {
                final MapEntry(key: String id, value: String label) = photos[i];
                final path = "assets/media/$id.jpg";
                return _Tile(
                  label: label,
                  onTap: () => unawaited(
                    c.openPage<void>(
                      Scaffold(
                        appBar: AppBar(title: Text(label)),
                        body: Center(
                          child: InteractiveViewer(
                            child: Image.asset(path, semanticLabel: label),
                          ),
                        ),
                      ),
                    ),
                  ),
                  child: Image.asset(
                    path,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                  ),
                );
              },
            )
          else
            for (final (day, events) in days) ...[
              SliverToBoxAdapter(
                child: Semantics(
                  header: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
                    child: Text(
                      photoDayLabel(day, now),
                      style: type(14, FontWeight.w600, cs.onSurface),
                    ),
                  ),
                ),
              ),
              SliverGrid.builder(
                gridDelegate: _grid,
                itemCount: events.length,
                itemBuilder: (c, i) {
                  final Event e = events[i];
                  final MediaInfo media = e.media!;
                  return _Tile(
                    key: ValueKey(e.id),
                    label: _isVideo(media) ? "Video" : "Photo",
                    onTap: () => unawaited(_open(c, ref, live, e)),
                    child: MediaView(
                      session: session,
                      media: media,
                      radius: 0,
                      grid: true,
                    ),
                  );
                },
              ),
            ],
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(c).bottom + 24),
          ),
        ],
      );
    }

    return ContactBackdrop(
      session: session,
      contact: person,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: cs.surface.withValues(alpha: 0),
          scrolledUnderElevation: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "Shared media",
                style: type(17, FontWeight.w600, cs.onSurface),
              ),
              if (count > 0)
                Text(
                  photos == null
                      ? _summary(live.length - videos, videos)
                      : _summary(count, 0),
                  style: type(12.5, FontWeight.w500, cs.primary).merge(figures),
                ),
            ],
          ),
        ),
        body: SafeArea(top: false, bottom: false, child: body),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(DiagnosticsProperty<LoomSession>("session", session));
  }
}

/// One square of the grid: its picture under a ripple, so a press shows on
/// top of the photo.
class _Tile extends StatelessWidget {
  const new({
    required this.label,
    required this.onTap,
    required this.child,
    super.key,
  });
  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext c) => Semantics(
    button: true,
    label: label,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: Theme.of(c).colorScheme.surfaceContainerHigh,
          child: IgnorePointer(child: child),
        ),
        Material(
          type: MaterialType.transparency,
          child: InkWell(onTap: onTap),
        ),
      ],
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

/// The page with nothing to show: a plain note, not a card.
class _Empty extends StatelessWidget {
  const new({required this.title, required this.detail});
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Container(
            width: 72,
            height: 72,
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: cs.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Symbols.photo_library_rounded,
              size: 32,
              color: cs.onSecondaryContainer,
            ),
          ),
          Text(
            title,
            textAlign: TextAlign.center,
            style: type(16, FontWeight.w600, cs.onSurface),
          ),
          if (detail case final detail?)
            Text(
              detail,
              textAlign: TextAlign.center,
              style: type(13.5, FontWeight.w400, cs.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(StringProperty("detail", detail));
  }
}
