import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'graph_model.dart';
import 'palette.dart';
import 'plane_painter.dart';
import 'scene_light.dart';
import 'scene_mesh.dart';
import 'surface_scene.dart';

/// Where the 3D scene is seen from.
class Camera {
  const Camera({
    this.yaw = -1.9,
    this.pitch = 0.6,
    this.zoom = 1,
    this.distance = defaultDistance,
  });

  static const double defaultDistance = 25;
  static const double minDistance = 8;
  static const double maxDistance = 60;

  static const double minPitch = 0.04;
  static const double maxPitch = 1.45;
  static const double minZoom = 1e-4;
  static const double maxZoom = 1e4;

  final double yaw;
  final double pitch;

  /// Scene units per graph unit. The scene keeps its size, so zooming out shows
  /// more of the graph instead of a smaller one.
  final double zoom;

  /// How far away the camera is, in scene units.
  final double distance;

  Camera copyWith({
    double? yaw,
    double? pitch,
    double? zoom,
    double? distance,
  }) => Camera(
    yaw: yaw ?? this.yaw,
    pitch: (pitch ?? this.pitch).clamp(minPitch, maxPitch),
    zoom: (zoom ?? this.zoom).clamp(minZoom, maxZoom),
    distance: (distance ?? this.distance).clamp(minDistance, maxDistance),
  );
}

/// Projects scene points onto the canvas.
class Projection {
  Projection(Camera camera, Rect stage)
    : _centre = stage.center,
      _distance = camera.distance,
      _scale = _scaleFor(stage) {
    final cosYaw = math.cos(camera.yaw);
    final sinYaw = math.sin(camera.yaw);
    final cosPitch = math.cos(camera.pitch);
    final sinPitch = math.sin(camera.pitch);
    _back = (x: cosYaw * cosPitch, y: sinYaw * cosPitch, z: sinPitch);
    _right = (x: -sinYaw, y: cosYaw, z: 0);
    _up = (x: -cosYaw * sinPitch, y: -sinYaw * sinPitch, z: cosPitch);
  }

  final double _distance;

  /// Closer than this, points are too near or behind the camera.
  static const double nearest = 1;

  /// On tall screens the scene runs past the sides, which uses the height.
  static double _scaleFor(Rect stage) =>
      1.6 * math.min(stage.width * 1.55, stage.height * 1.05);

  /// Scene units from the middle of the [stage] to its top, seen from the side.
  static double halfHeight(Rect stage, double distance) =>
      stage.height / 2 / (_scaleFor(stage) / distance);

  final Offset _centre;
  final double _scale;

  /// Direction from the scene to the camera.
  late final Direction _back;
  late final Direction _right;
  late final Direction _up;

  double depth(double x, double y, double z) =>
      _distance - (x * _back.x + y * _back.y + z * _back.z);

  Offset project(double x, double y, double z) {
    final scale = _scale / depth(x, y, z);
    return Offset(
      _centre.dx + (x * _right.x + y * _right.y) * scale,
      _centre.dy - (x * _up.x + y * _up.y + z * _up.z) * scale,
    );
  }

  /// Projects many points at once, without an object for each.
  void projectAll(
    Float32List positions,
    Float32List xs,
    Float32List ys,
    Float32List depths,
  ) {
    for (var k = 0; k < xs.length; k++) {
      final x = positions[k * 3];
      final y = positions[k * 3 + 1];
      final z = positions[k * 3 + 2];
      final away = depth(x, y, z);
      final scale = _scale / away;
      depths[k] = away;
      xs[k] = _centre.dx + (x * _right.x + y * _right.y) * scale;
      ys[k] = _centre.dy - (x * _up.x + y * _up.y + z * _up.z) * scale;
    }
  }
}

/// Collects triangles and draws them in one call.
class _Triangles {
  _Triangles(int capacity)
    : _positions = Float32List(capacity * 6),
      _colors = Int32List(capacity * 3);

  final Float32List _positions;
  final Int32List _colors;
  int _first = 0;
  int _count = 0;

  void add(
    double ax,
    double ay,
    int a,
    double bx,
    double by,
    int b,
    double cx,
    double cy,
    int c,
  ) {
    final p = _count * 6;
    final q = _count * 3;
    _positions[p] = ax;
    _positions[p + 1] = ay;
    _positions[p + 2] = bx;
    _positions[p + 3] = by;
    _positions[p + 4] = cx;
    _positions[p + 5] = cy;
    _colors[q] = a;
    _colors[q + 1] = b;
    _colors[q + 2] = c;
    _count++;
  }

  /// A line of the given width, made of two triangles.
  void addLine(
    double ax,
    double ay,
    double bx,
    double by,
    int color,
    double width,
  ) {
    final length = math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay));
    // Also skips lines that are not a number.
    if (!(length > 0)) return;
    final nx = -(by - ay) / length * width / 2;
    final ny = (bx - ax) / length * width / 2;
    add(
      ax + nx,
      ay + ny,
      color,
      ax - nx,
      ay - ny,
      color,
      bx + nx,
      by + ny,
      color,
    );
    add(
      ax - nx,
      ay - ny,
      color,
      bx + nx,
      by + ny,
      color,
      bx - nx,
      by - ny,
      color,
    );
  }

  /// Draws what was added since the last call.
  void flush(Canvas canvas) {
    if (_count == _first) return;
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_positions, _first * 6, _count * 6),
      colors: Int32List.sublistView(_colors, _first * 3, _count * 3),
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    vertices.dispose();
    _first = _count;
  }
}

/// Lines and labels of the axes, which are drawn in between the graphs.
typedef _AxisLine = ({Offset from, Offset to, double width, double depth});
typedef _AxisLabel = ({TextPainter text, Offset at, double depth});

/// Draws the lit floor, the axes and every visible equation.
///
/// There is no depth buffer, so everything is drawn from far to near.
class SurfacePainter extends CustomPainter {
  SurfacePainter({
    required this.scene,
    required this.model,
    required this.progress,
    required this.camera,
    required this.stage,
    required this.labelSize,
  }) : super(repaint: Listenable.merge([scene, progress, camera]));

  final SurfaceScene scene;
  final GraphModel model;
  final Animation<double> progress;
  final ValueNotifier<Camera> camera;
  final Rect stage;
  final double labelSize;

  /// Graphs are revealed from low x to high x.
  double get _sweep => progress.value >= 1
      ? double.infinity
      : -Scene.extent + 2 * Scene.extent * progress.value;

  /// Graph units between two axis ticks.
  double get _tickStep => gridStep(0.999 / camera.value.zoom);

  /// Scene units between two axis ticks.
  double get _tickSpacing => _tickStep * camera.value.zoom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || stage.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    // Bring the scene up to date before any part of it is drawn.
    final mesh = scene.mesh;
    final projection = Projection(camera.value, stage);
    _paintFloor(canvas, projection);
    final (lines, labels) = _buildAxes(projection);
    _paintGraphs(canvas, size, projection, mesh, lines, labels);
  }

  void _paintFloor(Canvas canvas, Projection projection) {
    const count = Scene.floorPoints;
    final hasShadow = model.options.contains(GraphOption.shadow);
    final sweep = _sweep;
    final light = scene.light;
    final positions = Float32List(count * count * 2);
    final colors = Int32List(count * count);
    final depths = Float32List(count * count);
    for (var k = 0; k < count * count; k++) {
      final x = Scene.floorCoordinate(k % count);
      final y = Scene.floorCoordinate(k ~/ count);
      final point = projection.project(x, y, scene.floorHeight);
      depths[k] = projection.depth(x, y, scene.floorHeight);
      positions[k * 2] = point.dx;
      positions[k * 2 + 1] = point.dy;

      // Shadows arrive with the part of the graph that casts them.
      final reveal = hasShadow
          ? ((sweep - x + 0.6) / 1.2).clamp(0.0, 1.0)
          : 0.0;
      final sun = 1 + (light.floorSun[k] - 1) * reveal;
      final sky = 1 + (light.floorSky[k] - 1) * reveal;
      final fade = _floorFade(x, y);
      int channel(double base, double skyTint, double sunTint, double ground) {
        final lit = base * (skyTint * sky + sunTint * sun);
        return ((lit * fade + ground * (1 - fade)).clamp(0.0, 1.0) * 255)
            .round();
      }

      colors[k] =
          0xFF000000 |
          channel(0.38, 0.42, 0.84, Palette.ground.r) << 16 |
          channel(0.42, 0.45, 0.80, Palette.ground.g) << 8 |
          channel(0.52, 0.52, 0.74, Palette.ground.b);
    }
    final indices = Uint16List(Scene.floorCells * Scene.floorCells * 6);
    var n = 0;
    for (var j = 0; j < Scene.floorCells; j++) {
      for (var i = 0; i < Scene.floorCells; i++) {
        final k = j * count + i;
        final corners = [k, k + 1, k + count, k + count + 1];
        if (corners.any((corner) => depths[corner] < Projection.nearest)) {
          continue;
        }
        for (final corner in [
          k,
          k + 1,
          k + count,
          k + 1,
          k + count + 1,
          k + count,
        ]) {
          indices[n++] = corner;
        }
      }
    }
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      positions,
      colors: colors,
      indices: indices,
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    vertices.dispose();

    final spacing = _tickSpacing;
    final limit = (Scene.floorExtent / spacing).floor();
    final grid = _Triangles((2 * limit + 1) * 2 * limit * 4);
    for (var line = -limit; line <= limit; line++) {
      for (var from = -limit; from < limit; from++) {
        final opacity =
            0.22 * _floorFade(line * spacing, (from + 0.5) * spacing);
        if (opacity < 0.01) continue;
        final color = Palette.soft.withValues(alpha: opacity).toARGB32();
        final (a, b, c) = (
          line * spacing,
          from * spacing,
          (from + 1) * spacing,
        );
        final floor = scene.floorHeight;
        if (projection.depth(a, b, floor) < Projection.nearest ||
            projection.depth(a, c, floor) < Projection.nearest ||
            projection.depth(b, a, floor) < Projection.nearest ||
            projection.depth(c, a, floor) < Projection.nearest) {
          continue;
        }
        for (final (start, end) in [
          (projection.project(a, b, floor), projection.project(a, c, floor)),
          (projection.project(b, a, floor), projection.project(c, a, floor)),
        ]) {
          grid.addLine(start.dx, start.dy, end.dx, end.dy, color, 1);
        }
      }
    }
    grid.flush(canvas);
  }

  static double _floorFade(double x, double y) {
    final distance = math.sqrt(x * x + y * y);
    final t = ((Scene.floorExtent - 0.5 - distance) / 7).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// The axes run to the edges of the screen, so the scene has no visible end.
  (List<_AxisLine>, List<_AxisLabel>) _buildAxes(Projection projection) {
    const step = 0.25;
    final lines = <_AxisLine>[];
    final labels = <_AxisLabel>[];
    final area = stage.deflate(16);
    final spacing = _tickSpacing;
    final hasNumbers = model.options.contains(GraphOption.numbers);

    for (var axis = 0; axis < 3; axis++) {
      Direction at(double t) =>
          (x: axis == 0 ? t : 0, y: axis == 1 ? t : 0, z: axis == 2 ? t : 0);
      Offset project(Direction p) => projection.project(p.x, p.y, p.z);
      double depth(Direction p) => projection.depth(p.x, p.y, p.z);

      double reach(double limit) {
        final direction = limit.sign;
        var t = 0.0;
        while (t < limit.abs()) {
          final next = at((t + step) * direction);
          if (depth(next) < 2 || !area.contains(project(next))) break;
          t += step;
        }
        return t * direction;
      }

      final to = reach(axis == 2 ? 24 : Scene.extent);
      final from = reach(axis == 2 ? scene.floorHeight : -Scene.extent);
      void addLine(Direction a, Direction b, double width) => lines.add((
        from: project(a),
        to: project(b),
        width: width,
        // Slightly nearer, so a line lying on a graph stays visible.
        depth: (depth(a) + depth(b)) / 2 - 0.35,
      ));

      for (var t = from; t < to - 1e-6; t += step) {
        addLine(at(t), at(math.min(t + step, to)), 1.6);
      }

      // Seen end on, an axis has no room for its numbers.
      final room = (project(at(spacing)) - project(at(0))).distance;
      for (
        var tick = (from / spacing).ceil();
        tick * spacing < to - 0.6;
        tick++
      ) {
        if (tick == 0) continue;
        final p = at(tick * spacing);
        // Ticks are short and upright, or level on the upright axis.
        final (dx, dz) = axis == 2 ? (0.09, 0.0) : (0.0, 0.09);
        addLine(
          (x: p.x - dx, y: p.y, z: p.z - dz),
          (x: p.x + dx, y: p.y, z: p.z + dz),
          1.6,
        );
        if (!hasNumbers || room < 14) continue;
        final number = gridLabel(tick, _tickStep, labelSize);
        labels.add((
          text: number,
          at:
              project(p) +
              (axis == 2
                  ? Offset(-number.width - 7, -number.height / 2)
                  : Offset(-number.width / 2, 6)),
          depth: depth(p) - 0.6,
        ));
      }

      final tip = project(at(to));
      final along = tip - project(at(to - 0.5));
      if (to < 1 || along.distance < 1) continue;
      final forward = along / along.distance;
      final side = Offset(-forward.dy, forward.dx) * 4.5;
      for (final wing in [side, -side]) {
        lines.add((
          from: tip,
          to: tip - forward * 9 + wing,
          width: 2,
          depth: depth(at(to)) - 0.35,
        ));
      }
      final name = TextPainter(
        text: TextSpan(
          text: const ['x', 'y', 'z'][axis],
          style: TextStyle(
            fontFamily: 'Console',
            fontSize: labelSize,
            color: Palette.ink,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      labels.add((
        text: name,
        at:
            tip +
            Offset(-forward.dy, forward.dx) * 13 -
            Offset(name.width / 2, name.height / 2),
        depth: 0,
      ));
    }
    return (lines, labels);
  }

  void _paintGraphs(
    Canvas canvas,
    Size size,
    Projection projection,
    SceneMesh mesh,
    List<_AxisLine> axisLines,
    List<_AxisLabel> labels,
  ) {
    const meshLineOpacity = 0.35;
    final count = mesh.vertexCount;
    final xs = Float32List(count);
    final ys = Float32List(count);
    final depths = Float32List(count);
    projection.projectAll(mesh.positions, xs, ys, depths);

    final corners = mesh.triangles;
    final edges = model.options.contains(GraphOption.mesh)
        ? mesh.lines
        : Int32List(0);
    final triangleCount = corners.length ~/ 3;
    final edgeCount = edges.length ~/ 2;
    final curves = mesh.curves;
    final curveCount = curves.length ~/ 2;
    final firstCurve = triangleCount + edgeCount;
    final firstAxis = firstCurve + curveCount;
    final itemCount = firstAxis + axisLines.length;

    // Sort by depth with buckets, which is much faster than comparing.
    const buckets = 4096;
    const nearest = Projection.nearest;
    final farthest = camera.value.distance + 30;
    final bucketOf = Uint16List(itemCount);
    final starts = Int32List(buckets + 1);
    void place(int item, double depth) {
      final share = ((farthest - depth) / (farthest - nearest)).clamp(0.0, 1.0);
      final bucket = (share * (buckets - 1)).toInt();
      bucketOf[item] = bucket;
      starts[bucket + 1]++;
    }

    for (var i = 0; i < triangleCount; i++) {
      final (a, b, c) = (
        corners[i * 3],
        corners[i * 3 + 1],
        corners[i * 3 + 2],
      );
      place(i, (depths[a] + depths[b] + depths[c]) / 3);
    }
    for (var i = 0; i < edgeCount; i++) {
      final (a, b) = (edges[i * 2], edges[i * 2 + 1]);
      // Slightly nearer than the triangles on either side of the line.
      place(triangleCount + i, (depths[a] + depths[b]) / 2 - 0.12);
    }
    for (var i = 0; i < curveCount; i++) {
      final (a, b) = (curves[i * 2], curves[i * 2 + 1]);
      place(firstCurve + i, (depths[a] + depths[b]) / 2 - 0.3);
    }
    for (var i = 0; i < axisLines.length; i++) {
      place(firstAxis + i, axisLines[i].depth);
    }
    for (var i = 0; i < buckets; i++) {
      starts[i + 1] += starts[i];
    }
    final order = Int32List(itemCount);
    for (var item = 0; item < itemCount; item++) {
      order[starts[bucketOf[item]]++] = item;
    }

    final front = scene.front;
    final back = scene.back;
    final positions = mesh.positions;
    final sweep = _sweep;
    final axisColor = Palette.soft.toARGB32();
    final triangles = _Triangles(
      triangleCount + (itemCount - triangleCount) * 2,
    );
    labels.sort((a, b) => b.depth.compareTo(a.depth));
    var nextLabel = 0;

    bool isTooNear(int k) => depths[k] < nearest;
    bool isOffScreen(double a, double b, double limit) =>
        a < 0 && b < 0 || a > limit && b > limit;

    for (final item in order) {
      if (nextLabel < labels.length) {
        final share = 1 - bucketOf[item] / (buckets - 1);
        final depth = nearest + share * (farthest - nearest);
        while (nextLabel < labels.length && labels[nextLabel].depth > depth) {
          triangles.flush(canvas);
          _paintLabel(canvas, labels[nextLabel++]);
        }
      }

      if (item >= firstAxis) {
        final line = axisLines[item - firstAxis];
        triangles.addLine(
          line.from.dx,
          line.from.dy,
          line.to.dx,
          line.to.dy,
          axisColor,
          line.width,
        );
        continue;
      }
      if (item >= firstCurve) {
        final i = (item - firstCurve) * 2;
        final (a, b) = (curves[i], curves[i + 1]);
        if (positions[a * 3] > sweep || positions[b * 3] > sweep) continue;
        if (isTooNear(a) || isTooNear(b)) continue;
        // Solid, except where the whole scene fades out.
        final alpha = math.min(255, (front[a] >>> 24) * 2.2).round();
        final color = alpha << 24 | (front[a] & 0xFFFFFF);
        triangles.addLine(xs[a], ys[a], xs[b], ys[b], color, 3.5);
        continue;
      }
      if (item >= triangleCount) {
        final i = (item - triangleCount) * 2;
        final (a, b) = (edges[i], edges[i + 1]);
        if (positions[a * 3] > sweep || positions[b * 3] > sweep) continue;
        if (isOffScreen(xs[a], xs[b], size.width) ||
            isOffScreen(ys[a], ys[b], size.height)) {
          continue;
        }
        if (isTooNear(a) || isTooNear(b)) continue;
        final alpha = ((front[a] >>> 24) * meshLineOpacity).round();
        if (alpha == 0) continue;
        triangles.addLine(xs[a], ys[a], xs[b], ys[b], alpha << 24, 1.2);
        continue;
      }

      final (a, b, c) = (
        corners[item * 3],
        corners[item * 3 + 1],
        corners[item * 3 + 2],
      );
      if (positions[a * 3] > sweep ||
          positions[b * 3] > sweep ||
          positions[c * 3] > sweep) {
        continue;
      }
      final (ax, ay, bx, by, cx, cy) = (
        xs[a],
        ys[a],
        xs[b],
        ys[b],
        xs[c],
        ys[c],
      );
      if (isOffScreen(ax, bx, size.width) && isOffScreen(ax, cx, size.width) ||
          isOffScreen(ay, by, size.height) &&
              isOffScreen(ay, cy, size.height)) {
        continue;
      }
      if ((front[a] | front[b] | front[c]) >>> 24 == 0) continue;
      if (isTooNear(a) || isTooNear(b) || isTooNear(c)) continue;
      final cross = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
      // Canvas y grows downward, so the front of a triangle turns negative.
      final colors = cross < 0 ? front : back;
      triangles.add(ax, ay, colors[a], bx, by, colors[b], cx, cy, colors[c]);
    }
    triangles.flush(canvas);
    while (nextLabel < labels.length) {
      _paintLabel(canvas, labels[nextLabel++]);
    }
  }

  static void _paintLabel(Canvas canvas, _AxisLabel label) => label.text
    ..paint(canvas, label.at)
    ..dispose();

  @override
  bool shouldRepaint(SurfacePainter oldDelegate) =>
      oldDelegate.scene != scene ||
      oldDelegate.model != model ||
      oldDelegate.progress != progress ||
      oldDelegate.camera != camera ||
      oldDelegate.stage != stage ||
      oldDelegate.labelSize != labelSize;
}
