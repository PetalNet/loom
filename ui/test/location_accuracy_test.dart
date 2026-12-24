import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/data/location.dart";

void main() {
  test("invalid accuracy never breaks a valid location pin", () {
    for (final String value in ["9" * 400, "35oops", "3.5.1", "-4"]) {
      final GeoPoint point = parseGeo("geo:12,34;u=$value")!;
      check(point.accuracy).isNull();
      check(geoUri(point)).equals("geo:12.000000,34.000000");
    }
    check(parseGeo("geo:12,34;U=3.5;foo=bar")!.accuracy).equals(3.5);
  });
}
