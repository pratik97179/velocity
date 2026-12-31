import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'equation.dart';
import 'graph_model.dart';
import 'palette.dart';

/// Size of the 3D scene, in scene units. Zooming sets how much of the graph
/// fits into it.
abstract final class Scene {
  /// Surfaces cover -extent to extent in x and y.
  static const double extent = 5;

  /// Cells along each side of a surface. Eight cells make one unit.
  static const int cells = 80;
  static const int points = cells + 1;
  static const double cell = 2 * extent / cells;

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
/// part of the surface up to [maxX] counts, and nothing is above [top].
bool isBlocked(
  Float64List heights,
  double x,
  double y,
  double z,
  Direction ray, {
  required double step,
  required double top,
  double maxX = double.infinity,
}) {
  var side = 0;
  for (var distance = 0.05; distance < 18; distance += step) {
    final height = z + ray.z * distance;
    if (height > top) return false;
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

typedef _LightRequest = ({
  List<Float64List> surfaces,
  double top,
  double floorHeight,
});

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
SceneLight _traceLight(_LightRequest request) {
  final (:surfaces, :top, :floorHeight) = request;
  bool isOpen(double x, double y, double z, Direction ray) => !surfaces.any(
    (heights) => isBlocked(heights, x, y, z, ray, step: 0.25, top: top),
  );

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
    floor.sun[k] = openShare(_sunRays, x, y, floorHeight);
    floor.sky[k] = 0.4 + 0.6 * openShare(_skyRays, x, y, floorHeight);
  }
  return (surfaces: lights, floor: floor);
}

/// Steepness of a surface along x and y at a grid point.
({double x, double y}) slopeAt(Float64List heights, int i, int j) {
  final k = j * Scene.points + i;
  final height = heights[k];
  return (
    x: _slope(
      i > 0 ? heights[k - 1] : double.nan,
      height,
      i < Scene.cells ? heights[k + 1] : double.nan,
    ),
    y: _slope(
      j > 0 ? heights[k - Scene.points] : double.nan,
      height,
      j < Scene.cells ? heights[k + Scene.points] : double.nan,
    ),
  );
}

/// Slope through a point, using whichever of its neighbours exist.
double _slope(double before, double at, double after) {
  if (before.isNaN) return after.isNaN ? 0 : (after - at) / Scene.cell;
  if (after.isNaN) return (at - before) / Scene.cell;
  return (after - before) / (2 * Scene.cell);
}

/// Shades surface points. Works from tables, because every point is shaded again
/// on each frame of a zoom.
abstract final class _Shading {
  static const int _shades = 256;
  static const int _levels = 1024;

  /// Red, green and blue of every speed colour, then of the plain colour.
  ///
  /// Light adds up correctly only on linear values, not on stored ones.
  static final Float32List _base = Float32List.fromList([
    for (var i = 0; i <= _shades; i++)
      for (final value in _channels(
        i < _shades
            ? Palette.speedAt(i / (_shades - 1))
            : const Color(0xFFBFC8DA),
      ))
        math.pow(value, 1.15).toDouble(),
  ]);

  static final Uint8List _output = Uint8List.fromList([
    for (var i = 0; i <= _levels; i++)
      (math.pow(i / _levels, 0.92) * 255).round(),
  ]);

  static List<double> _channels(Color color) => [color.r, color.g, color.b];

  static int shadeAt(double position) => (position * (_shades - 1)).round();
  static const int plain = _shades;

  /// The ARGB colour of a point. [up] is how far it faces upwards, and [sky] and
  /// [sun] are how much of each light reaches it.
  static int lit(int shade, double up, double sky, double sun) {
    final mix = up * 0.5 + 0.5;
    final k = shade * 3;
    final red = _base[k] * ((0.54 + 0.16 * mix) * sky + 0.50 * sun);
    final green = _base[k + 1] * ((0.55 + 0.18 * mix) * sky + 0.47 * sun);
    final blue = _base[k + 2] * ((0.60 + 0.20 * mix) * sky + 0.42 * sun);
    return 0xFF000000 | _byte(red) << 16 | _byte(green) << 8 | _byte(blue);
  }

  static int _byte(double value) =>
      _output[value >= 1 ? _levels : (value * _levels).toInt()];
}

/// A surface ready to draw: heights, plus a colour for each side of each point.
class SurfaceMesh {
  SurfaceMesh._(this.heights, Light light, Set<GraphOption> options)
    : above = Int32List(heights.length),
      below = Int32List(heights.length) {
    final count = heights.length;
    final slopeX = Float64List(count);
    final slopeY = Float64List(count);
    final steepness = Float64List(count);
    for (var k = 0; k < count; k++) {
      if (heights[k].isNaN) {
        steepness[k] = double.nan;
        continue;
      }
      final slope = slopeAt(heights, k % Scene.points, k ~/ Scene.points);
      slopeX[k] = slope.x;
      slopeY[k] = slope.y;
      steepness[k] = math.sqrt(slope.x * slope.x + slope.y * slope.y);
    }
    // A fifth of the points is plenty to find the slowest and fastest.
    final scale = SpeedScale([for (var k = 0; k < count; k += 5) steepness[k]]);
    final hasColour = options.contains(GraphOption.colour);
    final hasShadow = options.contains(GraphOption.shadow);
    for (var k = 0; k < count; k++) {
      if (heights[k].isNaN) continue;
      final up = 1 / math.sqrt(1 + steepness[k] * steepness[k]);
      final facing =
          up *
          (sunDirection.z -
              slopeX[k] * sunDirection.x -
              slopeY[k] * sunDirection.y);
      final shade = hasColour
          ? _Shading.shadeAt(scale(steepness[k]))
          : _Shading.plain;
      above[k] = _Shading.lit(
        shade,
        up,
        hasShadow ? light.sky[k] : 1,
        // Even a point in full shadow keeps some light, so colours stay clear.
        _wrapped(facing) * (hasShadow ? 0.3 + 0.7 * light.sun[k] : 1),
      );
      below[k] = _Shading.lit(shade, -up, 0.95, 0.5 * _wrapped(-facing));
    }
  }

  /// Lets light reach around a surface, so slopes facing away are not black.
  static double _wrapped(double facing) => math.max(0, 0.35 + 0.65 * facing);

  final Float64List heights;

  /// ARGB colours seen from above and from below.
  final Int32List above;
  final Int32List below;
}

/// Turns the visible surfaces of a [GraphModel] into meshes.
class SurfaceScene extends ChangeNotifier {
  /// [zoom] is the number of scene units per graph unit.
  SurfaceScene(this._model, this._zoom) {
    _model.addListener(_update);
    _zoom.addListener(_update);
  }

  final GraphModel _model;
  final ValueListenable<double> _zoom;
  List<SurfaceMesh> _meshes = const [];
  Light floor = Light(Scene.floorPoints * Scene.floorPoints);

  List<Float64List> _heights = const [];
  List<Light> _lights = const [];
  bool _isTracing = false;
  bool _isDisposed = false;

  /// Highest and lowest point shown, in scene units. Set to fit the screen.
  double get heightLimit => _heightLimit;
  double _heightLimit = 4;
  set heightLimit(double value) {
    if (value == _heightLimit) return;
    _heightLimit = value;
    _isStale = true;
  }

  /// The floor sits just under the surfaces, so their shadows stay close.
  double get floorHeight => _floorHeight;
  double _floorHeight = -2;

  /// Just above the surfaces, so a low one does not leave a long bare axis.
  double get axisHeight => _axisHeight;
  double _axisHeight = 3;

  /// Halfway between the floor and the top of the axis.
  double get middle => (_floorHeight + _axisHeight) / 2;

  bool _isStale = true;

  /// Rebuilt only when read, so several changes within one frame cost no more
  /// than one.
  List<SurfaceMesh> get meshes {
    if (_isStale) {
      _isStale = false;
      _refresh();
    }
    return _meshes;
  }

  void _update() {
    if (_model.space != GraphSpace.solid) return;
    _isStale = true;
    notifyListeners();
  }

  void _refresh() {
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
      var lowest = 0.0;
      var highest = 0.0;
      for (final surface in heights) {
        for (final height in surface) {
          if (height < lowest) lowest = height;
          if (height > highest) highest = height;
        }
      }
      _floorHeight = math.min(lowest - 1, -2);
      _axisHeight = math.min(math.max(highest + 1, 3), _heightLimit);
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
    final zoom = _zoom.value;
    final heights = Float64List(Scene.points * Scene.points);
    for (var k = 0; k < heights.length; k++) {
      values[x] = Scene.coordinate(k % Scene.points) / zoom;
      values[y] = Scene.coordinate(k ~/ Scene.points) / zoom;
      final height = equation.evaluate(values) * zoom;
      heights[k] = height.abs() <= _heightLimit ? height : double.nan;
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
      final light = await compute(_traceLight, (
        surfaces: traced,
        top: _heightLimit,
        floorHeight: _floorHeight,
      ));
      if (_isDisposed) return;
      if (light.surfaces.length == _heights.length) {
        _lights = light.surfaces;
        floor = light.floor;
        _rebuild();
        notifyListeners();
      }
    } while (!identical(traced, _heights));
    _isTracing = false;
  }

  void _rebuild() {
    _meshes = [
      for (var i = 0; i < _heights.length; i++)
        SurfaceMesh._(_heights[i], _lights[i], _model.options),
    ];
  }

  @override
  void dispose() {
    _isDisposed = true;
    _model.removeListener(_update);
    _zoom.removeListener(_update);
    super.dispose();
  }
}
