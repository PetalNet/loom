import "package:geolocator/geolocator.dart";

/// A point from an RFC 5870 `geo:` URI, such as `geo:38.6,-90.2;u=35`.
typedef GeoPoint = ({double lat, double lon, double? accuracy});

GeoPoint? parseGeo(String? uri) {
  final RegExpMatch? m = RegExp(
    r"^geo:(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)(?:,[^;]*)?((?:;[^;]*)*)$",
    caseSensitive: false,
  ).firstMatch(uri?.trim() ?? "");
  if (m == null) return null;
  final double lat = double.parse(m[1]!);
  final double lon = double.parse(m[2]!);
  if (lat.abs() > 90 || lon.abs() > 180) return null;
  final RegExpMatch? u = RegExp(
    r";u=(\d+(?:\.\d+)?)(?:;|$)",
    caseSensitive: false,
  ).firstMatch(m[3] ?? "");
  // An oversized decimal can parse as infinity, which cannot be rounded
  // for the location bubble. Keep the pin without an accuracy label.
  final double? accuracy = u == null ? null : double.parse(u[1]!);
  return (
    lat: lat,
    lon: lon,
    accuracy: accuracy != null && accuracy.isFinite ? accuracy : null,
  );
}

String geoUri(GeoPoint p) =>
    "geo:${p.lat.toStringAsFixed(6)},${p.lon.toStringAsFixed(6)}"
    "${p.accuracy == null ? "" : ";u=${p.accuracy!.round()}"}";

String coords(GeoPoint p) =>
    "${p.lat.toStringAsFixed(5)}, ${p.lon.toStringAsFixed(5)}";

/// The device's current position. Asks for permission on the first tap
/// (browser prompt on the web, the system dialog on Android) and throws
/// [LocationUnavailable] with a reason the user can act on.
Future<GeoPoint> currentLocation() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw const LocationUnavailable("Location is turned off on this device.");
  }
  LocationPermission perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) {
    perm = await Geolocator.requestPermission();
  }
  if (perm == LocationPermission.denied ||
      perm == LocationPermission.deniedForever) {
    throw const LocationUnavailable(LocationUnavailable.blocked);
  }
  final Position p = await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(timeLimit: Duration(seconds: 20)),
  );
  return (lat: p.latitude, lon: p.longitude, accuracy: p.accuracy);
}

class LocationUnavailable implements Exception {
  const new(this.reason);

  /// Permission was refused; on Android the composer line opens the app's
  /// settings.
  static const blocked = "Location blocked. Allow it in settings.";
  final String reason;
  @override
  String toString() => reason;
}
