import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/people/domain/room_address.dart";

// #260: which text is a room's address, and which link leads to one. The
// core reads an address again, as strictly (core/src/joining.rs).
void main() {
  const alias = "#allotment:else.test";
  const id = "!club:else.test";
  final hash = "!${"aZ0-_xY9q" * 4}abcdefg";

  RoomLink? link(String url) => roomLink(Uri.parse(url));

  test("only an address written in full is a room", () {
    for (final ok in [
      alias,
      id,
      hash,
      "#a/b?c:[2001:db8::1]:8448",
      "#a:10.0.0.1",
    ]) {
      check(because: ok, roomAddress(ok)).equals(ok);
    }
    for (final String bad in [
      "",
      "allotment",
      "#allotment",
      "@ann:else.test",
      "#:else.test",
      "#a:",
      "#a: else.test",
      " $alias",
      "$alias ",
      "$alias\n",
      "#a b:else.test",
      "#a:else.test/x",
      "#a:else.test:port",
      "#a:els\u0435.test",
      "#\u0430llotment:else.test",
      "#a\u202e:else.test",
      "#a\u200b:else.test",
      "#${"a" * 250}:else.test",
      hash.substring(0, 43),
    ]) {
      check(because: bad, roomAddress(bad)).isNull();
    }
  });

  test("a matrix.to link gives its room and the servers it names", () {
    for (final url in [
      "https://matrix.to/#/$alias",
      "https://matrix.to/#/%23allotment%3Aelse.test",
      "https://matrix.to/#/%23allotment:else.test/",
      "https://matrix.to/#/%23allotment:else.test/%24event",
    ]) {
      final RoomLink? to = link(url);
      check(because: url, to?.address).equals(alias);
      check(to!.via).isEmpty();
      check(because: url, to.message).equals(url.endsWith("event"));
    }
    final RoomLink? to = link(
      "https://matrix.to/#/!club:else.test?via=a.test&via=a.test"
      "&via=bad%20host&via=b%E2%80%AE.test&x=y&via=b.test:8448&via=c.test"
      "&via=d.test",
    );
    check(to?.address).equals(id);
    check(to!.via).deepEquals(["a.test", "b.test:8448", "c.test"]);
  });

  test("any other link is not one", () {
    for (final url in [
      "https://matrix.to/#/@ann:else.test",
      "https://matrix.to/#/",
      "https://matrix.to/$alias",
      "http://matrix.to/#/$alias",
      "https://matrix.to.else.test/#/$alias",
      "https://matrix.to@else.test/#/$alias",
      "https://ann@matrix.to/#/$alias",
      "https://matrix.to:444/#/$alias",
      "https://matrix.to/x#/$alias",
      "https://matrix.to/?x#/$alias",
      // Encoded twice, or with what can't be seen, or no text at all.
      "https://matrix.to/#/%2523allotment:else.test",
      "https://matrix.to/#/%23a%E2%80%AE:else.test",
      "https://matrix.to/#/%23a%FF:else.test",
    ]) {
      check(because: url, link(url)).isNull();
    }
    check(typedRoom("https://matrix.to/#/$alias")?.address).equals(alias);
    check(typedRoom(alias)?.address).equals(alias);
    check(typedRoom("allotment")).isNull();
  });
}
