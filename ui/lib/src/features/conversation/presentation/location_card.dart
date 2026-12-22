import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:url_launcher/url_launcher.dart";

import "../../../app/theme.dart";
import "../../composer/data/location.dart";

/// A shared location in a bubble: pin, coordinates and accuracy; tapping
/// opens it in OpenStreetMap. Loom draws no map tiles yet.
class LocationCard extends StatelessWidget {
  const new(this.point, {required this.ink, super.key});
  final GeoPoint point;
  final Color ink;

  Uri get _map => Uri.https("www.openstreetmap.org", "/", {
    "mlat": "${point.lat}",
    "mlon": "${point.lon}",
  }).replace(fragment: "map=16/${point.lat}/${point.lon}");

  @override
  Widget build(BuildContext c) => Tooltip(
    message: "Open in OpenStreetMap",
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => launchUrl(_map, mode: LaunchMode.externalApplication),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: ink.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Symbols.location_on_rounded, color: ink, size: 22),
            ),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text("Location", style: type(15, FontWeight.w600, ink)),
                  Text(
                    [
                      coords(point),
                      if (point.accuracy case final a?) "±${a.round()} m",
                    ].join(" · "),
                    style: type(13, FontWeight.w400, ink.withValues(alpha: .8)),
                  ),
                ],
              ),
            ),
            Icon(Symbols.open_in_new_rounded, size: 16, color: ink),
          ],
        ),
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<GeoPoint>("point", point))
      ..add(ColorProperty("ink", ink));
  }
}
