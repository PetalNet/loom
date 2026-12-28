// Made-up shared reels, posts and stories for the preview and the tests
// (docs/shared-posts.md). No such account or post exists.
import "../../session/domain/session.dart";

/// Robin's chat, oldest first: shares on Instagram ([ig]) and Messenger
/// ([fb]), with [day] the preview's midnight.
List<Event> madeUpShares(Endpoint ig, Endpoint fb, DateTime day) {
  Event at(
    String id,
    Endpoint route,
    int minute, {
    ShareKind? kind,
    MediaInfo? media,
    String? link,
    String? caption,
    String? words,
    String body = "",
    bool own = false,
  }) => Event(
    id: id,
    roomId: route.roomId,
    time: day.add(Duration(minutes: minute)),
    // As the core words a share's text.
    body: kind == null ? body : words ?? caption ?? link ?? "",
    kind: media == null
        ? "text"
        : media.mimetype!.startsWith("video/")
        ? "video"
        : "image",
    delivery: own ? Delivery.sent : Delivery.received,
    sender: own ? null : "@robin:example.org",
    media: media,
    share: kind == null
        ? null
        : SharedPost(kind: kind, url: link, caption: caption, words: words),
  );
  MediaInfo picture(String name, int width, int height) => MediaInfo(
    source: name,
    filename: "$name.jpg",
    mimetype: "image/jpeg",
    width: width,
    height: height,
    size: BigInt.from(40000),
  );
  MediaInfo clip(int width, int height, int ms) => MediaInfo(
    source: "launch.webm",
    thumbnail: "launch",
    filename: "launch.webm",
    mimetype: "video/webm",
    width: width,
    height: height,
    size: BigInt.from(582843),
    durationMs: BigInt.from(ms),
  );
  const reel = "https://www.instagram.com/reel/EXAMPLE";
  const post = "https://www.instagram.com/p/EXAMPLE";
  return [
    at(
      "share-old-post",
      ig,
      500,
      kind: ShareKind.post,
      media: picture("coffee", 1080, 1350),
      link: "${post}1/",
      caption:
          "Slow morning at the kiln. The blue glaze finally came out the way "
          "it was meant to, after nine tries and one cracked bowl.",
    ),
    at(
      "share-video-post",
      fb,
      510,
      kind: ShareKind.post,
      media: clip(1280, 720, 14200),
      link: "https://www.facebook.com/kilnandoak/p/EXAMPLE2/",
      caption: "Opening the kiln",
    ),
    at(
      "share-poster",
      ig,
      520,
      kind: ShareKind.reel,
      media: picture("astronaut", 1080, 1920),
      link: "${reel}3/",
    ),
    at(
      "share-story",
      ig,
      530,
      kind: ShareKind.story,
      media: picture("hubble_deep_field", 1080, 1920),
      link: "https://www.instagram.com/stories/lena.outside/4/",
    ),
    at(
      "share-story-reply",
      fb,
      540,
      kind: ShareKind.storyReply,
      media: picture("brick", 1080, 1920),
      words: "where is that?",
    ),
    at("share-text", ig, 550, body: "look at these"),
    at(
      "share-reel",
      fb,
      560,
      kind: ShareKind.reel,
      media: clip(1080, 1920, 6000),
      link: "https://www.facebook.com/reel/5/",
      caption: "last swim of the year",
      words: "this is so you",
    ),
  ];
}
