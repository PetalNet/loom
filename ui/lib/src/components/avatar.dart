import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/networks/registry.dart" show roomMapProvider;
import "../features/people/application/address_book.dart";
import "../features/people/domain/app_profile.dart";
import "../features/session/application/account.dart";
import "../features/session/domain/session.dart";
import "../features/settings/application/control.dart";
import "../features/settings/application/preferences.dart";
import "agent_badge.dart";
import "identity.dart";
import "network_mark.dart";
import "photo.dart";
import "small_image.dart";

typedef AvatarArt = ({
  Map<String, String> photos,
  Set<String> element,
  Map<String, IconData> icons,
});

final avatarArtProvider = Provider<AvatarArt?>((_) => null);

/// The official mautrix mark, a cat in square brackets on white: the photo
/// of every bridge bot's chat (#437).
const mautrixMark = "assets/bridges/mautrix.png";

class Avatar extends ConsumerWidget {
  const new(
    this.p, {
    this.size = 48,
    this.badges = true,
    this.active,
    this.onlyBadge,
    this.photoSource,
    this.shownAt,
    this.unread = 0,
    this.raised = 0,
    super.key,
  });
  final Contact p;
  final double size;
  final bool badges;
  final String? active;
  final String? onlyBadge;

  /// A media source to show when the room itself has no avatar, such as a
  /// DM partner's avatar taken from their messages.
  final String? photoSource;

  /// The size this photo is already on screen at, if another page shows it:
  /// see [MatrixPhoto.shownAt].
  final double? shownAt;

  /// The chat's unread count where the avatar stands for a chat row: its
  /// marks bump when it rises.
  final int unread;

  /// Where the networks' marks are: 0 in the lower right corner, 1 in the
  /// upper left, for a face whose lower right carries something else. In
  /// between they shrink away from one and grow at the other.
  final double raised;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final AvatarArt? art = ref.watch(avatarArtProvider);
    final String? photo = art?.photos[p.id];
    final IconData? icon = art?.icons[p.id];
    final LoomSession? session = ref.watch(accountProvider).value;
    final Control? control = session == null
        ? null
        : ref
              .watch(
                controlProvider(session)
                    .select((p) => (p, p.appearanceRevision)),
              )
              .$1;
    bool enabled(Endpoint r, NetworkOption key) =>
        control?.value(key.name, true, scope: roomScope(r.roomId)) ?? true;

    // Routes follow conversation chip order. An explicit account filter
    // changes the displayed badge without changing the send destination.
    final List<Endpoint> routes = [
      ...p.routes.where((r) => r.roomId == active),
      ...p.routes.where((r) => r.roomId != active),
    ];
    final identities = <String>{};
    final List<Endpoint> nets = [
      for (final r in routes)
        if ((onlyBadge == null || r.roomId == onlyBadge) &&
            enabled(r, NetworkOption.icon) &&
            identities.add(control?.account(r.roomId) ?? r.network.name))
          r,
    ];
    // Past three networks, two marks and a +N chip keep the photo visible.
    final slots = p.agent ? 2 : 3;
    final int extra = nets.length > slots ? nets.length - (slots - 1) : 0;
    final List<Endpoint> shown = nets
        .take(extra > 0 ? slots - 1 : slots)
        .toList()
        .reversed
        .toList();
    // Mock geometry: a 16 dp badge on 40 dp avatars, 20 dp on 64 dp pins,
    // lifted off the avatar by a shadow ([MarkWrap]). The ring sits inside
    // the avatar's square bounds so nothing pokes past its lower-right
    // edge (review 12-03); more networks fan out to the left.
    // Small avatars take a 14 dp mark and a 1.5 dp ring, inside the
    // avatar's bounds, so the ring's rounded corner clears a centred
    // initial (review 12-03); desktop9's 16 dp mark only fits by
    // overhanging the circle, which round 3 ruled out.
    // A live room's own avatar, or its DM partner's.

    final Uint8List? savedPhoto = session == null || art != null
        ? null
        : ref.watch(
            addressBookProvider(session).select((book) => book.photo(p.id)),
          );
    final String? customSource =
        session == null || art != null || savedPhoto != null
        ? null
        : ref.watch(
            addressBookProvider(session)
                .select((book) => book.avatarSource(p.id)),
          );
    // The management chat of one of this account's own bridges, or of a bot
    // the person added to Settings > Bridges, wears the mautrix mark, whatever photo the bot gave itself (#437); its network
    // is on the badge. Only a photo chosen for it on this device comes
    // first. A member that only calls itself a bridge bot keeps its own.
    final (
      :bool bot,
      :String? identity,
      :String? avatar,
      faces: IList<Typer>? twoFaces,
    ) = session == null || photo != null || savedPhoto != null
        ? (bot: false, identity: null, avatar: null, faces: null)
        : ref.watch(
            roomMapProvider(session).select((rooms) {
              // Nothing an unanswered invite names is fetched (#242).
              final Iterable<RoomSummary> linked = p.routes
                  .map((r) => rooms.value?[r.roomId])
                  .nonNulls
                  .where((r) => !r.invite);
              return (
                // Use the same ID as sender faces and notifications. A
                // linked contact keeps one colour across route changes.
                identity: linked.length == 1
                    ? linked.first.partner ?? linked.first.id
                    : null,
                bot:
                    linked.isNotEmpty &&
                    linked.every(
                      (r) =>
                          ownBridgeBot(r) ||
                          managedBot(r, added: control?.addedBot(r.id)) != null,
                    ),
                avatar: linked.map((r) => r.avatar).nonNulls.firstOrNull,
                faces: linked
                    .where((r) => r.faces.length >= 2)
                    .firstOrNull
                    ?.faces
                    .lock,
              );
            }),
          );
    final String? source = customSource ?? avatar ?? photoSource;
    // A group without a photo shows two of its people, the most recently
    // active in front (Eli 12-05; Beeper's stacked faces).
    final IList<Typer> faces = bot || source != null || photo != null
        ? const IListConst<Typer>([])
        : twoFaces ?? const IListConst<Typer>([]);
    final mark = size >= 56 ? 20.0 : 14.0;
    final ring = size >= 56 ? 2.0 : 1.5;
    // How much of the +N chip shows from behind the last mark.
    final double chip = extra == 0 ? 0.0 : mark * .6 + ring;
    final double step = mark * (extra == 0 ? .75 : .55);
    Widget badge(Endpoint r) {
      final Widget icon = art?.element.contains(p.id) ?? false
          ? Mark(r.network, size: mark, app: MatrixApp.element)
          : roomMark(control, r.roomId, r.network, mark);
      if (enabled(r, NetworkOption.colour)) {
        return icon;
      }
      // Map RGB to luminance while keeping transparency and the avatar intact.
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          .2126,
          .7152,
          .0722,
          0,
          0,
          .2126,
          .7152,
          .0722,
          0,
          0,
          .2126,
          .7152,
          .0722,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]),
        child: icon,
      );
    }

    final squared = p.kind == Kind.channels;
    final Widget fallback = _initial(p, size, icon, identity ?? p.id);
    final tile = Container(
      width: size,
      height: size,
      // A visible tonal fill on both the sidebar and the pane
      // (review 12-03), so the badge sits on something.
      color: Theme.of(c).colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: savedPhoto != null
          ? Image(
              image: SmallImage(
                savedPhoto,
                side: (size * MediaQuery.devicePixelRatioOf(c)).ceil(),
              ),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            )
          : bot
          ? Image.asset(
              mautrixMark,
              width: size,
              height: size,
              fit: BoxFit.cover,
              semanticLabel: "mautrix",
            )
          : photo == null && source != null && session != null
          ? MatrixPhoto(
              source: source,
              size: size,
              shownAt: shownAt,
              fallback: fallback,
            )
          : photo != null
          ? Image.asset(
              "assets/avatars/$photo.jpg",
              width: size,
              height: size,
              fit: BoxFit.cover,
            )
          : fallback,
    );
    final Widget drawn = SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // A channel is a place, not a person: a rounded square, and never
          // its members' faces (#436).
          if (faces.length >= 2 && session != null && !squared)
            _FaceStack(faces: faces, size: size)
          else if (squared)
            ClipRRect(
              borderRadius: BorderRadius.circular(channelRadius(size)),
              child: tile,
            )
          else
            ClipOval(child: tile),
          // There with no marks too, so a chat's first one grows in like
          // any later one.
          if (badges)
            Positioned(
              top: raised < .5 ? null : 0,
              left: raised < .5 ? null : 0,
              bottom: raised < .5 ? 0 : null,
              right: raised < .5 ? 0 : null,
              child: Transform.scale(
                scale: (1 - 2 * raised).abs(),
                // The marks swell together when a message arrives unread.
                child: MarkBump(
                  count: unread,
                  child: SizedBox(
                    width: nets.isEmpty && !p.agent
                        ? 0
                        : mark +
                              2 * ring +
                              (shown.length - 1 + (p.agent ? 1 : 0)) * step +
                              chip,
                    height: mark + 2 * ring,
                    child: Stack(
                      // The shadow reaches past the marks' own box.
                      clipBehavior: Clip.none,
                      children: [
                        // The +N chip tucks behind the last mark, with its
                        // count centred in the part left showing.
                        if (extra > 0)
                          Positioned(
                            key: const ValueKey("more"),
                            left: 0,
                            top: 0,
                            child: MarkAppear(
                              child: MarkWrap(
                                size: mark,
                                ring: ring,
                                child: Container(
                                  width: mark,
                                  height: mark,
                                  alignment: Alignment.centerLeft,
                                  decoration: BoxDecoration(
                                    color: Theme.of(c)
                                        .colorScheme
                                        .surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(
                                      markRadius(mark),
                                    ),
                                  ),
                                  child: SizedBox(
                                    width: chip - ring,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        "+$extra",
                                        style: type(
                                          mark * .55,
                                          FontWeight.w700,
                                          Theme.of(c).colorScheme.onSurface,
                                        ).copyWith(height: 1),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (p.agent)
                          Positioned(
                            key: const ValueKey("agent"),
                            right: shown.length * step,
                            top: 0,
                            child: MarkAppear(
                              child: AgentMark(size: mark, ring: ring),
                            ),
                          ),
                        // A mark the chat gains grows in while the ones
                        // before it slide over to make room, in one move.
                        for (final (i, n) in shown.indexed)
                          AnimatedPositioned(
                            key: ValueKey(n.roomId),
                            duration: MediaQuery.disableAnimationsOf(c)
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            curve: swift,
                            right: (shown.length - 1 - i) * step,
                            top: 0,
                            child: MarkAppear(
                              child: MarkWrap(
                                size: mark,
                                ring: ring,
                                child: badge(n),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return drawn;
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("p", p))
      ..add(DoubleProperty("size", size))
      ..add(DiagnosticsProperty<bool>("badges", badges))
      ..add(StringProperty("photoSource", photoSource))
      ..add(DoubleProperty("shownAt", shownAt))
      ..add(IntProperty("unread", unread))
      ..add(DoubleProperty("raised", raised))
      ..add(StringProperty("onlyBadge", onlyBadge))
      ..add(StringProperty("active", active));
  }
}

/// Two people as one avatar: the older face up and to the right, the most
/// recent one down and to the left in front, cut out of it by a ring. The
/// diagonal runs this way so the network badge in the lower right corner
/// never covers a face's initial.
class _FaceStack extends ConsumerWidget {
  const new({required this.faces, required this.size});
  final IList<Typer> faces;
  final double size;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Profiles profiles = ref.watch(profilesProvider(session));
    final double face = size * .64;
    final ring = size >= 56 ? 2.0 : 1.5;
    Widget one(Typer t) => ClipOval(
      child: Container(
        width: face,
        height: face,
        color: nameHue(t.userId),
        alignment: Alignment.center,
        child: MatrixPhoto(
          source: t.avatar,
          size: face,
          fallback: Text(
            t.name.trim().isEmpty
                ? "?"
                : t.name.trim().characters.first.toUpperCase(),
            style: type(
              face * .42,
              FontWeight.w500,
              initialInk,
            ).copyWith(height: 1),
          ),
        ),
      ),
    );
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned(right: 0, top: 0, child: one(profiles.typer(faces[1]))),
          Positioned(
            left: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.all(ring),
              decoration: BoxDecoration(
                color: Theme.of(c).scaffoldBackgroundColor,
                shape: BoxShape.circle,
              ),
              child: one(profiles.typer(faces[0])),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<Typer>("faces", faces))
      ..add(DoubleProperty("size", size));
  }
}

/// A channel avatar's corner radius: 14 dp at row sizes, in step with the
/// size below and above them (#436).
double channelRadius(double size) => size >= 40 && size <= 48 ? 14 : size * .3;

/// The first letters of up to [count] words of [name]. Null for a number-only
/// contact, which gets a person, not "+" (review 12-03).
String? initials(String name, int count) =>
    RegExp(r"^[+\d\s().-]*$").hasMatch(name)
    ? null
    : name
          .trim()
          .split(RegExp(r"\s+"))
          .take(count)
          .map((s) => s.characters.first.toUpperCase())
          .join();

/// The avatar's initial (or an icon) when there is no photo.
///
/// Channels keep two letters even at row size. Leave the bottom corner
/// clear for their network badge.
Widget _initial(Contact p, double size, IconData? icon, String id) {
  final channel = p.kind == Kind.channels;
  final String? letters = initials(p.name, channel || size >= 56 ? 2 : 1);
  if (letters == null) {
    return Icon(
      p.kind == Kind.chats
          ? Symbols.person_rounded
          : channel
          ? Symbols.tag_rounded
          : icon ?? Symbols.asterisk_rounded,
      size: size * (size >= 56 ? .48 : .44),
    );
  }
  return ColoredBox(
    color: nameHue(id),
    child: Align(
      alignment: channel ? const Alignment(0, -.12) : Alignment.center,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          letters,
          maxLines: 1,
          textAlign: TextAlign.center,
          style:
              type(
                size *
                    (channel
                        ? .34
                        : size >= 56
                        ? .4
                        : .36),
                FontWeight.w500,
                initialInk,
              ).copyWith(
                height: 1,
                leadingDistribution: TextLeadingDistribution.even,
              ),
        ),
      ),
    ),
  );
}
