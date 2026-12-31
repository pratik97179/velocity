import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'equation.dart';
import 'graph_model.dart';
import 'palette.dart';

/// Size of the 3D scene, in graph units.
abstract final class Scene {
  /// Surfaces cover -extent to extent in x and y.
  static const double extent = 5;

  /// Heights beyond this are cut off.
  static const double maxHeight = 3.6;

  /// Cells along each side of a surface. Eight cells make one unit.
  static const int cells = 80;
  static const int points = cells + 1;
  static const double cell = 2 * extent / cells;

  static const double floorHeight = -3.4;
  static const double floorExtent = 9;
  static const int floorCells = 60;
  static const int floorPoints = floorCells + 1;

  static double coordinate(int index) => -extent + index * cell;
  static double floorCoordinate(int index) =>
      -floorExtent + index * 2 * floorExtent / floorCells;
}

/// Height of a surface between its grid points, or NaN where it has none.
double heightAt(Float64List heights, double x, double y) {
  final column = (x + Scene.extent) / Scene.cell;
  final row = (y + Scene.extent) / Scene.cell;
  if (column < 0 || row < 0 || column >= Scene.cells || row >= Scene.cells) {
    return double.nan;
  }
  final i = column.floor();
  final j = row.floor();
  final s = column - i;
  final t = row - j;
  final k = j * Scene.points + i;
  return (heights[k] * (1 - s) + heights[k + 1] * s) * (1 - t) +
      (heights[k + Scene.points] * (1 - s) +
              heights[k + Scene.points + 1] * s) *
          t;
}

/// True when a surface lies between a point and wherever the [ray] leads.
///
/// A surface is a thin sheet, so it blocks a ray that changes sides. Only the
/// part of the surface up to [maxX] counts.
bool isBlocked(
  Float64List heights,
  double x,
  double y,
  double z,
  Direction ray, {
  required double step,
  double maxX = double.infinity,
}) {
  var side = 0;
  for (var distance = 0.05; distance < 18; distance += step) {
    final height = z + ray.z * distance;
    if (height > Scene.maxHeight) return false;
    final atX = x + ray.x * distance;
    final surface = atX > maxX
        ? double.nan
        : heightAt(heights, atX, y + ray.y * distance);
    if (surface.isNaN) {
      side = 0;
      continue;
    }
    final next = height > surface ? 1 : -1;
    if (side != 0 && next != side) return true;
    side = next;
  }
  return false;
}

/// How much light reaches each point, from 0 to 1.
class Light {
  Light(int count)
    : sun = Float32List(count)..fillRange(0, count, 1),
      sky = Float32List(count)..fillRange(0, count, 0.9);

  /// Direct light. Low values are in shadow.
  final Float32List sun;

  /// Ambient light. Low values are in dips and under the surface.
  final Float32List sky;
}

typedef SceneLight = ({List<Light> surfaces, Light floor});

typedef Direction = ({double x, double y, double z});

Direction unit(double x, double y, double z) {
  final length = math.sqrt(x * x + y * y + z * z);
  return (x: x / length, y: y / length, z: z / length);
}

final Direction sunDirection = unit(0.5, -0.42, 0.9);

/// Several nearby directions give shadows a soft edge.
final List<Direction> _sunRays = [
  for (final (x, y) in const [
    (0.0, 0.0),
    (0.13, 0.0),
    (-0.13, 0.0),
    (0.0, 0.13),
    (0.0, -0.13),
  ])
    unit(sunDirection.x + x, sunDirection.y + y, sunDirection.z),
];

final List<Direction> _skyRays = [
  for (var i = 0; i < 8; i++)
    () {
      final up = 0.25 + 0.7 * i / 7;
      final out = math.sqrt(1 - up * up);
      return (x: math.cos(i * 2.4) * out, y: math.sin(i * 2.4) * out, z: up);
    }(),
];

/// Traces light through the scene. Runs in the background because it is far too
/// slow for one frame.
SceneLight _traceLight(List<Float64List> surfaces) {
  bool isOpen(double x, double y, double z, Direction ray) =>
      !surfaces.any((heights) => isBlocked(heights, x, y, z, ray, step: 0.25));

  double openShare(List<Direction> rays, double x, double y, double z) {
    var open = 0;
    for (final ray in rays) {
      if (isOpen(x, y, z, ray)) open++;
    }
    return open / rays.length;
  }

  final lights = [
    for (final heights in surfaces)
      () {
        final light = Light(heights.length);
        for (var k = 0; k < heights.length; k++) {
          if (heights[k].isNaN) continue;
          final i = k % Scene.points;
          final j = k ~/ Scene.points;
          final slope = slopeAt(heights, i, j);
          final normal = unit(-slope.x, -slope.y, 1);
          // Start just above the surface so it does not shade itself.
          final x = Scene.coordinate(i) + normal.x * 0.06;
          final y = Scene.coordinate(j) + normal.y * 0.06;
          final z = heights[k] + normal.z * 0.06;
          light.sun[k] = openShare(_sunRays, x, y, z);
          final sky = 0.35 + 0.65 * openShare(_skyRays, x, y, z);
          light.sky[k] = sky * sky;
        }
        return light;
      }(),
  ];

  final floor = Light(Scene.floorPoints * Scene.floorPoints);
  for (var k = 0; k < floor.sun.length; k++) {
    final x = Scene.floorCoordinate(k % Scene.floorPoints);
    final y = Scene.floorCoordinate(k ~/ Scene.floorPoints);
    floor.sun[k] = openShare(_sunRays, x, y, Scene.floorHeight);
    floor.sky[k] = 0.4 + 0.6 * openShare(_skyRays, x, y, Scene.floorHeight);
  }
  return (surfaces: lights, floor: floor);
}

/// Steepness of a surface along x and y at a grid point.
({double x, double y}) slopeAt(Float64List heights, int i, int j) {
  final centre = heights[j * Scene.points + i];
  double along(int di, int dj) {
    double read(int sign) {
      final column = i + di * sign;
      final row = j + dj * sign;
      if (column < 0 || row < 0 || column > Scene.cells || row > Scene.cells) {
        return double.nan;
      }
      return heights[row * Scene.points + column];
    }

    final before = read(-1);
    final after = read(1);
    if (before.isNaN && after.isNaN) return 0;
    if (before.isNaN) return (after - centre) / Scene.cell;
    if (after.isNaN) return (centre - before) / Scene.cell;
    return (after - before) / (2 * Scene.cell);
  }

  return (x: along(1, 0), y: along(0, 1));
}

/// A surface ready to draw: heights, plus a colour for each side of each point.
class SurfaceMesh {
  SurfaceMesh._(this.heights, this._light, Set<GraphOption> options)
    : above = Int32List(heights.length),
      below = Int32List(heights.length) {
    final slopes = [
      for (var k = 0; k < heights.length; k++)
        slopeAt(heights, k % Scene.points, k ~/ Scene.points),
    ];
    final steepness = [
      for (var k = 0; k < heights.length; k++)
        heights[k].isNaN
            ? double.nan
            : math.sqrt(slopes[k].x * slopes[k].x + slopes[k].y * slopes[k].y),
    ];
    final scale = SpeedScale(steepness);
    final hasColour = options.contains(GraphOption.colour);
    final hasShadow = options.contains(GraphOption.shadow);
    for (var k = 0; k < heights.length; k++) {
      if (heights[k].isNaN) continue;
      final normal = unit(-slopes[k].x, -slopes[k].y, 1);
      final base = hasColour
          ? Palette.speedAt(scale(steepness[k]))
          : const Color(0xFFBFC8DA);
      final facing = math.max(
        0.0,
        normal.x * sunDirection.x +
            normal.y * sunDirection.y +
            normal.z * sunDirection.z,
      );
      above[k] = _lit(
        base,
        up: normal.z,
        sky: hasShadow ? _light.sky[k] : 1,
        sun: facing * (hasShadow ? _light.sun[k] : 1),
      );
      below[k] = _lit(base, up: -normal.z, sky: 0.45, sun: 0);
    }
  }

  final Float64List heights;
  final Light _light;

  /// ARGB colours seen from above and from below.
  final Int32List above;
  final Int32List below;

  static int _lit(
    Color base, {
    required double up,
    required double sky,
    required double sun,
  }) {
    final mix = up * 0.5 + 0.5;
    int channel(double value, double low, double high, double sunTint) {
      final light = (low + (high - low) * mix) * sky * 0.9 + sunTint * sun;
      // Light adds up correctly only on linear values, not on stored ones.
      final lit = math.pow(value, 1.45) * light;
      return (math.pow(lit.clamp(0.0, 1.0), 0.92) * 255).round();
    }

    return 0xFF000000 |
        channel(base.r, 0.30, 0.50, 1.05) << 16 |
        channel(base.g, 0.27, 0.58, 0.98) << 8 |
        channel(base.b, 0.30, 0.72, 0.86);
  }
}

/// Turns the visible surfaces of a [GraphModel] into meshes.
class SurfaceScene extends ChangeNotifier {
  SurfaceScene(this._model) {
    _model.addListener(_update);
    _update();
  }

  final GraphModel _model;
  List<SurfaceMesh> meshes = const [];
  Light floor = Light(Scene.floorPoints * Scene.floorPoints);

  List<Float64List> _heights = const [];
  List<Light> _lights = const [];
  bool _isTracing = false;
  bool _isDisposed = false;

  void _update() {
    if (_model.space != GraphSpace.solid) return;
    final heights = [
      for (final item in _model.items)
        if (item.isDrawn) _sample(item.equation!),
    ];
    final hasMoved =
        heights.length != _heights.length ||
        Iterable<int>.generate(heights.length)
            .any((i) => !_isSame(heights[i], _heights[i]));
    if (hasMoved) {
      _heights = heights;
      // Keep the old light until the new one is ready, so nothing flashes.
      _lights = [
        for (var i = 0; i < heights.length; i++)
          i < _lights.length ? _lights[i] : Light(heights[i].length),
      ];
      _trace();
    }
    _rebuild();
  }

  Float64List _sample(Equation equation) {
    final values = _model.values;
    final x = variableIndex('x');
    final y = variableIndex('y');
    final heights = Float64List(Scene.points * Scene.points);
    for (var k = 0; k < heights.length; k++) {
      values[x] = Scene.coordinate(k % Scene.points);
      values[y] = Scene.coordinate(k ~/ Scene.points);
      final height = equation.evaluate(values);
      heights[k] = height.abs() <= Scene.maxHeight ? height : double.nan;
    }
    return heights;
  }

  static bool _isSame(Float64List a, Float64List b) {
    for (var k = 0; k < a.length; k++) {
      if (a[k] != b[k] && !(a[k].isNaN && b[k].isNaN)) return false;
    }
    return true;
  }

  Future<void> _trace() async {
    if (_isTracing) return;
    _isTracing = true;
    // Dragging a slider changes the heights again while light is being traced.
    List<Float64List> traced;
    do {
      traced = _heights;
      final light = await compute(_traceLight, traced);
      if (_isDisposed) return;
      if (light.surfaces.length == _heights.length) {
        _lights = light.surfaces;
        floor = light.floor;
        _rebuild();
      }
    } while (!identical(traced, _heights));
    _isTracing = false;
  }

  void _rebuild() {
    meshes = [
      for (var i = 0; i < _heights.length; i++)
        SurfaceMesh._(_heights[i], _lights[i], _model.options),
    ];
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _model.removeListener(_update);
    super.dispose();
  }
}
