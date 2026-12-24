// Ported from Parker's Loom motion lab (Loom/examples/motion_lab/lib/knot_mesh.dart),
// with his approval, for the splash's formation.
// Parker's code is kept as written; these lints would restyle it.
// ignore_for_file: avoid_multiple_declarations_per_line

import "dart:math" as math;
import "dart:ui" as ui;

import "package:flutter/widgets.dart";

import "knot_model.dart";
import "network_palette.dart";

class ThreadMesh {
  new({this.dye, this.dyeMix = 0, this.radialSegments = 6});
  final int radialSegments;
  final Color? dye;
  final double dyeMix;
  final positions = <Offset>[];
  final shades = <Color>[];
  final triangles = <(double, int, int, int)>[];

  void add(
    List<KnotPoint> points,
    List<double> material,
    List<Color> palette,
    double radius, {
    bool closed = false,
    double capRoundness = 1,
  }) {
    final int sides = radialSegments;
    final int base = positions.length;
    final depths = <double>[];
    var rings = 0;
    void ring(
      KnotPoint p,
      KnotPoint tangent3,
      double r,
      double u,
      double tilt,
    ) {
      rings++;
      final ui.Offset tangent = tangent3.xy;
      final ui.Offset normal =
          Offset(-tangent.dy, tangent.dx) / math.max(tangent.distance, .00001);
      final KnotPoint unit = tangent3 * (1 / math.max(tangent3.length, .00001));
      // Orthonormal tube frame; B = T × N faces the camera.
      final binormal = KnotPoint(
        -unit.z * normal.dy,
        unit.z * normal.dx,
        unit.x * normal.dy - unit.y * normal.dx,
      );
      final ui.Color networkColor = threadColor(palette, u);
      final ui.Color color = dye == null
          ? networkColor
          : Color.lerp(networkColor, dye, dyeMix)!;
      for (var side = 0; side <= sides; side++) {
        final double angle = -math.pi / 2 + math.pi * side / sides;
        positions.add(
          p.xy +
              normal * (math.sin(angle) * r) +
              binormal.xy * (math.cos(angle) * r),
        );
        depths.add(p.z + binormal.z * math.cos(angle) * r);
        // Very restrained cylindrical lighting reveals contact without outlines.
        final double light = .84 + .16 * math.cos(angle) * math.cos(tilt);
        shades.add(
          Color.fromARGB(
            255,
            (color.r * 255 * light).round(),
            (color.g * 255 * light).round(),
            (color.b * 255 * light).round(),
          ),
        );
      }
    }

    // Hemispherical tips share the tube mesh and depth sort. No overlaid dots.
    final int capSteps = radialSegments;
    if (!closed) {
      final KnotPoint tangent = points[1] - points.first;
      final KnotPoint unit = tangent * (1 / math.max(tangent.length, .00001));
      for (var step = capSteps; step > 0; step--) {
        final double angle = math.pi / 2 * step / capSteps;
        ring(
          points.first - unit * (radius * math.sin(angle) * capRoundness),
          tangent,
          radius * math.cos(angle),
          material.first,
          angle,
        );
      }
    }
    for (var i = 0; i < points.length; i++) {
      final KnotPoint before =
          points[i == 0 ? (closed ? points.length - 2 : 0) : i - 1];
      final KnotPoint after =
          points[i == points.length - 1 ? (closed ? 1 : i) : i + 1];
      ring(points[i], after - before, radius, material[i], 0);
    }
    if (!closed) {
      final KnotPoint tangent = points.last - points[points.length - 2];
      final KnotPoint unit = tangent * (1 / math.max(tangent.length, .00001));
      for (var step = 1; step <= capSteps; step++) {
        final double angle = math.pi / 2 * step / capSteps;
        ring(
          points.last + unit * (radius * math.sin(angle) * capRoundness),
          tangent,
          radius * math.cos(angle),
          material.last,
          angle,
        );
      }
    }
    void triangle(int a, int b, int c) => triangles.add((
      (depths[a] + depths[b] + depths[c]) / 3,
      base + a,
      base + b,
      base + c,
    ));
    for (var i = 0; i < rings - 1; i++) {
      for (var side = 0; side < sides; side++) {
        final int a = i * (sides + 1) + side, b = a + sides + 1;
        triangle(a, b, a + 1);
        triangle(a + 1, b, b + 1);
      }
    }
  }

  void paint(Canvas canvas) {
    triangles.sort((a, b) => a.$1.compareTo(b.$1));
    final indices = <int>[];
    for (final (double, int, int, int) triangle in triangles) {
      indices.addAll([triangle.$2, triangle.$3, triangle.$4]);
    }
    final vertices = ui.Vertices(
      ui.VertexMode.triangles,
      positions,
      colors: shades,
      indices: indices,
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    vertices.dispose();
  }
}

/// Periodic interpolation: color and its first derivative agree at the seam.
Color threadColor(List<Color> palette, double u) {
  final double fraction = u % 1;
  final bool weighted = identical(palette, loomThreadPalette);
  final double position = fraction * palette.length;
  final int index = weighted
      ? loomPaletteStops
            .lastIndexWhere((stop) => stop <= fraction)
            .clamp(0, palette.length - 1)
      : position.floor();
  final double t = weighted
      ? (fraction - loomPaletteStops[index]) /
            (loomPaletteStops[index + 1] - loomPaletteStops[index])
      : position - index;
  final double blend = t * t * (3 - 2 * t);
  return Color.lerp(
    palette[index % palette.length],
    palette[(index + 1) % palette.length],
    blend,
  )!;
}
