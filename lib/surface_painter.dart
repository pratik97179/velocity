import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'graph_model.dart';
import 'palette.dart';
import 'plane_painter.dart';
import 'surface_scene.dart';

/// Where the 3D scene is seen from.
class Camera {
  const Camera({this.yaw = -0.95, this.pitch = 0.72, this.zoom = 1});

  static const double minPitch = 0.04;
  static const double maxPitch = 1.45;
  static const double minZoom = 1e-4;
  static const double maxZoom = 1e4;

  final double yaw;
  final double pitch;

  /// Scene units per graph unit. The scene keeps its size, so zooming out shows
  /// more of the graph instead of a smaller one.
  final double zoom;
}

/// Projects scene points onto the canvas.
class Projection {
  /// [middle] is the height shown at the centre of the [stage].
  Projection(Camera camera, Rect stage, double middle)
    : centre =
          stage.center +
          Offset(
            0,
            middle * math.cos(camera.pitch) * _scaleFor(stage) / _distance,
          ),
      _scale = _scaleFor(stage) {
    final cosYaw = math.cos(camera.yaw);
    final sinYaw = math.sin(camera.yaw);
    final cosPitch = math.cos(camera.pitch);
    final sinPitch = math.sin(camera.pitch);
    _back = (x: cosYaw * cosPitch, y: sinYaw * cosPitch, z: sinPitch);
    _right = (x: -sinYaw, y: cosYaw, z: 0);
    _up = (x: -cosYaw * sinPitch, y: -sinYaw * sinPitch, z: cosPitch);
    eye = (
      x: _back.x * _distance,
      y: _back.y * _distance,
      z: _back.z * _distance,
    );
  }

  /// On tall screens the corners of the scene may leave the sides, which uses
  /// the height much better.
  static double _scaleFor(Rect stage) =>
      1.6 * math.min(stage.width * 1.55, stage.height * 1.05);

  /// How far surfaces can rise and fall before they leave the [stage].
  static double heightLimitFor(Rect stage) {
    final unit = _scaleFor(stage) / _distance;
    return ((stage.height / 2 / unit - 3) / 0.75).clamp(4.0, 8.0);
  }

  final Offset centre;
  final double _scale;
  static const double _distance = 25;

  /// Direction from the scene to the camera.
  late final Direction _back;
  late final Direction _right;
  late final Direction _up;
  late final Direction eye;

  double depth(double x, double y, double z) =>
      _distance - (x * _back.x + y * _back.y + z * _back.z);

  /// Writes a point straight into [xs] and [ys], for the thousands of points on
  /// a surface.
  void projectInto(
    Float32List xs,
    Float32List ys,
    int k,
    double x,
    double y,
    double z,
  ) {
    final scale = _scale / depth(x, y, z);
    xs[k] = centre.dx + (x * _right.x + y * _right.y) * scale;
    ys[k] = centre.dy - (x * _up.x + y * _up.y + z * _up.z) * scale;
  }

  Offset project(double x, double y, double z) {
    final scale = _scale / depth(x, y, z);
    return Offset(
      centre.dx + (x * _right.x + y * _right.y) * scale,
      centre.dy - (x * _up.x + y * _up.y + z * _up.z) * scale,
    );
  }
}

/// Collects triangles and draws them in one call.
class _Triangles {
  _Triangles(int capacity)
    : _positions = Float32List(capacity * 6),
      _colors = Int32List(capacity * 3);

  final Float32List _positions;
  final Int32List _colors;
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
    if (length == 0) return;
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

  void paint(Canvas canvas) {
    if (_count == 0) return;
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_positions, 0, _count * 6),
      colors: Int32List.sublistView(_colors, 0, _count * 3),
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    vertices.dispose();
  }
}

/// A surface point on the canvas.
class _Projected {
  _Projected(int count) : x = Float32List(count), y = Float32List(count);

  final Float32List x;
  final Float32List y;
}

/// Draws the lit floor, the axes and every visible surface.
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

  static const int _meshLine = 0x59000000;
  static const double _axisLength = 6.1;

  /// The surface is revealed from low x to high x.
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
    final meshes = scene.meshes;
    final projection = Projection(camera.value, stage, scene.middle);
    _paintFloor(canvas, projection);
    _paintAxes(canvas, projection, isHidden: true);
    _paintSurfaces(canvas, projection, meshes);
    _paintAxes(canvas, projection, isHidden: false);
  }

  void _paintFloor(Canvas canvas, Projection projection) {
    const count = Scene.floorPoints;
    final hasShadow = model.options.contains(GraphOption.shadow);
    final sweep = _sweep;
    final positions = Float32List(count * count * 2);
    final colors = Int32List(count * count);
    for (var k = 0; k < count * count; k++) {
      final x = Scene.floorCoordinate(k % count);
      final y = Scene.floorCoordinate(k ~/ count);
      final point = projection.project(x, y, scene.floorHeight);
      positions[k * 2] = point.dx;
      positions[k * 2 + 1] = point.dy;

      // Shadows arrive with the part of the surface that casts them.
      final reveal = hasShadow
          ? ((sweep - x + 0.6) / 1.2).clamp(0.0, 1.0)
          : 0.0;
      final sun = 1 + (scene.floor.sun[k] - 1) * reveal;
      final sky = 1 + (scene.floor.sky[k] - 1) * reveal;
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

    final paint = Paint()..strokeWidth = 1;
    final spacing = _tickSpacing;
    final limit = (Scene.floorExtent / spacing).floor();
    for (var line = -limit; line <= limit; line++) {
      for (var from = -limit; from < limit; from++) {
        final opacity =
            0.22 * _floorFade(line * spacing, (from + 0.5) * spacing);
        if (opacity < 0.01) continue;
        paint.color = Palette.soft.withValues(alpha: opacity);
        final (a, b, c) = (
          line * spacing,
          from * spacing,
          (from + 1) * spacing,
        );
        canvas
          ..drawLine(
            projection.project(a, b, scene.floorHeight),
            projection.project(a, c, scene.floorHeight),
            paint,
          )
          ..drawLine(
            projection.project(b, a, scene.floorHeight),
            projection.project(c, a, scene.floorHeight),
            paint,
          );
      }
    }
  }

  static double _floorFade(double x, double y) {
    final distance = math.sqrt(x * x + y * y);
    final t = ((8.8 - distance) / 3.4).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  void _paintSurfaces(
    Canvas canvas,
    Projection projection,
    List<SurfaceMesh> meshes,
  ) {
    if (meshes.isEmpty) return;
    const points = Scene.points;
    final sweep = _sweep;
    // The last column slides along with the sweep, so the edge moves smoothly.
    final reached = sweep.isFinite
        ? ((sweep + Scene.extent) / Scene.cell).clamp(0.0, Scene.cells * 1.0)
        : Scene.cells * 1.0;
    final lastColumn = reached.ceil();
    if (lastColumn == 0) return;
    double columnAt(int i) =>
        i == lastColumn ? math.min(reached, i * 1.0) : i * 1.0;

    final projected = [
      for (final mesh in meshes)
        () {
          final result = _Projected(points * points);
          for (var j = 0; j < points; j++) {
            for (var i = 0; i <= lastColumn; i++) {
              final k = j * points + i;
              var z = mesh.heights[k];
              final column = columnAt(i);
              if (column < i) {
                z += (mesh.heights[k - 1] - z) * (i - column);
              }
              projection.projectInto(
                result.x,
                result.y,
                k,
                -Scene.extent + column * Scene.cell,
                Scene.coordinate(j),
                z,
              );
            }
          }
          return result;
        }(),
    ];

    final hasMesh = model.options.contains(GraphOption.mesh);
    final triangles = _Triangles(
      meshes.length * Scene.cells * Scene.cells * (hasMesh ? 6 : 2),
    );
    final columns = _farToNear(projection.eye.x, lastColumn);
    final rows = _farToNear(projection.eye.y, Scene.cells);
    final order = [for (var m = 0; m < meshes.length; m++) m];

    for (final i in columns) {
      for (final j in rows) {
        final k = j * points + i;
        if (meshes.length > 1) {
          // Within a cell, the surface further from the camera goes first.
          final x = Scene.coordinate(i);
          final y = Scene.coordinate(j);
          double depth(int m) {
            final z = meshes[m].heights[k];
            return z.isNaN ? 0 : projection.depth(x, y, z);
          }

          order.sort((a, b) => depth(b).compareTo(depth(a)));
        }
        for (final m in order) {
          _addCell(triangles, meshes[m], projected[m], i, j, hasMesh);
        }
      }
    }
    triangles.paint(canvas);

    if (sweep.isFinite) _paintSweepEdge(canvas, projected, meshes, lastColumn);
  }

  void _addCell(
    _Triangles triangles,
    SurfaceMesh mesh,
    _Projected at,
    int i,
    int j,
    bool hasMesh,
  ) {
    const points = Scene.points;
    final a = j * points + i;
    final b = a + 1;
    final c = a + points;
    final d = c + 1;
    final heights = mesh.heights;
    if ((heights[a] + heights[b] + heights[c] + heights[d]).isNaN) return;
    // A drop this large within one cell is a break, as in tan(x), not a slope.
    final span =
        math.max(
          math.max(heights[a], heights[b]),
          math.max(heights[c], heights[d]),
        ) -
        math.min(
          math.min(heights[a], heights[b]),
          math.min(heights[c], heights[d]),
        );
    if (span > scene.heightLimit) return;

    void triangle(int p, int q, int r) {
      final cross =
          (at.x[q] - at.x[p]) * (at.y[r] - at.y[p]) -
          (at.y[q] - at.y[p]) * (at.x[r] - at.x[p]);
      // Canvas y grows downward, so a side seen from above turns negative.
      final colors = cross < 0 ? mesh.above : mesh.below;
      triangles.add(
        at.x[p],
        at.y[p],
        colors[p],
        at.x[q],
        at.y[q],
        colors[q],
        at.x[r],
        at.y[r],
        colors[r],
      );
    }

    triangle(a, b, c);
    triangle(b, d, c);
    if (!hasMesh) return;
    const perUnit = Scene.cells ~/ (2 * Scene.extent);
    if (i % perUnit == 0) {
      triangles.addLine(at.x[a], at.y[a], at.x[c], at.y[c], _meshLine, 1.2);
    }
    if (j % perUnit == 0) {
      triangles.addLine(at.x[a], at.y[a], at.x[b], at.y[b], _meshLine, 1.2);
    }
  }

  void _paintSweepEdge(
    Canvas canvas,
    List<_Projected> projected,
    List<SurfaceMesh> meshes,
    int column,
  ) {
    final paint = Paint()
      ..color = Palette.ink
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var m = 0; m < meshes.length; m++) {
      for (var j = 0; j < Scene.cells; j++) {
        final k = j * Scene.points + column;
        final from = Offset(projected[m].x[k], projected[m].y[k]);
        final to = Offset(
          projected[m].x[k + Scene.points],
          projected[m].y[k + Scene.points],
        );
        if (from.isFinite && to.isFinite) canvas.drawLine(from, to, paint);
      }
    }
  }

  /// Cell numbers along one side, ending at the ones closest to the [eye].
  static List<int> _farToNear(double eye, int count) {
    final nearest = ((eye + Scene.extent) / Scene.cell).floor();
    return [for (var i = 0; i < count; i++) i]
      ..sort((a, b) => (b - nearest).abs().compareTo((a - nearest).abs()));
  }

  /// Draws the parts of the axes that a surface hides, or the parts it does not.
  void _paintAxes(
    Canvas canvas,
    Projection projection, {
    required bool isHidden,
  }) {
    const step = 0.2;
    final paint = Paint()
      ..color = Palette.soft
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (var axis = 0; axis < 3; axis++) {
      final from = axis == 2 ? scene.floorHeight : -_axisLength;
      final to = axis == 2 ? scene.axisHeight : _axisLength;
      Direction at(double t) =>
          (x: axis == 0 ? t : 0, y: axis == 1 ? t : 0, z: axis == 2 ? t : 0);
      Offset project(Direction p) => projection.project(p.x, p.y, p.z);

      for (var t = from; t < to - 1e-6; t += step) {
        final next = math.min(t + step, to);
        if (_isBehindSurface(at((t + next) / 2), projection) != isHidden) {
          continue;
        }
        canvas.drawLine(project(at(t)), project(at(next)), paint);
      }

      if (isHidden) continue;
      final spacing = _tickSpacing;
      // Seen end on, an axis has no room for its numbers.
      final room = (project(at(spacing)) - project(at(0))).distance;
      for (
        var tick = (from / spacing).ceil();
        tick * spacing < to - 0.2;
        tick++
      ) {
        if (tick == 0) continue;
        final p = at(tick * spacing);
        if (_isBehindSurface(p, projection)) continue;
        // Ticks are short and upright, or level on the upright axis.
        final (dx, dz) = axis == 2 ? (0.09, 0.0) : (0.0, 0.09);
        canvas.drawLine(
          projection.project(p.x - dx, p.y, p.z - dz),
          projection.project(p.x + dx, p.y, p.z + dz),
          paint,
        );
        if (!model.options.contains(GraphOption.numbers) || room < 14) {
          continue;
        }
        final number = gridLabel(tick, _tickStep, labelSize);
        final beside = axis == 2
            ? Offset(-number.width - 7, -number.height / 2)
            : Offset(-number.width / 2, 6);
        number
          ..paint(canvas, project(p) + beside)
          ..dispose();
      }
      final tip = project(at(to + 0.45));
      final base = project(at(to));
      final along = tip - base;
      if (along.distance > 1) {
        final side = Offset(-along.dy, along.dx) / along.distance * 4.5;
        canvas.drawPath(
          Path()..addPolygon([tip, base + side, base - side], true),
          Paint()..color = Palette.ink,
        );
      }
      final label = TextPainter(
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
      label
        ..paint(
          canvas,
          project(at(to + 0.95)) - Offset(label.width / 2, label.height / 2),
        )
        ..dispose();
    }
  }

  bool _isBehindSurface(Direction p, Projection projection) {
    final eye = projection.eye;
    final ray = unit(eye.x - p.x, eye.y - p.y, eye.z - p.z);
    return scene.meshes.any(
      (mesh) => isBlocked(
        mesh.heights,
        p.x,
        p.y,
        p.z,
        ray,
        step: 0.2,
        top: scene.heightLimit,
        maxX: _sweep,
      ),
    );
  }

  @override
  bool shouldRepaint(SurfacePainter oldDelegate) =>
      oldDelegate.scene != scene ||
      oldDelegate.model != model ||
      oldDelegate.progress != progress ||
      oldDelegate.camera != camera ||
      oldDelegate.stage != stage ||
      oldDelegate.labelSize != labelSize;
}
