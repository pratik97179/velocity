import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'graph_model.dart';
import 'palette.dart';
import 'scene_light.dart';
import 'scene_mesh.dart';

/// Shades points. Works from tables, because every point is shaded again on each
/// frame of a zoom.
abstract final class _Shading {
  static const int _shades = 256;
  static const int _levels = 1024;
  static const int plain = _shades;

  /// Red, green and blue of every speed colour, then of the plain colour.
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

  /// The ARGB colour of a point. [up] is how far it faces upwards, and [sky] and
  /// [sun] are how much of each light reaches it.
  static int lit(int shade, int alpha, double up, double sky, double sun) {
    final mix = up * 0.5 + 0.5;
    final k = shade * 3;
    final red = _base[k] * ((0.54 + 0.16 * mix) * sky + 0.50 * sun);
    final green = _base[k + 1] * ((0.55 + 0.18 * mix) * sky + 0.47 * sun);
    final blue = _base[k + 2] * ((0.60 + 0.20 * mix) * sky + 0.42 * sun);
    return alpha << 24 | _byte(red) << 16 | _byte(green) << 8 | _byte(blue);
  }

  static int _byte(double value) =>
      _output[value >= 1 ? _levels : (value * _levels).toInt()];
}

/// The equations of a [GraphModel] as a lit 3D scene.
class SurfaceScene extends ChangeNotifier {
  /// [zoom] is the number of scene units per graph unit.
  SurfaceScene(this._model, this._zoom) {
    _model.addListener(_update);
    _zoom.addListener(_update);
  }

  final GraphModel _model;
  final ValueListenable<double> _zoom;

  late SceneMesh _mesh;
  SceneLight _light = SceneLight(0);
  Int32List _front = Int32List(0);
  Int32List _back = Int32List(0);

  /// Graphs are cut off this far above and below z = 0. Set to fit the screen.
  double get heightLimit => _heightLimit;
  double _heightLimit = 8;
  double get floorHeight => _floorHeight;
  double _floorHeight = -6;

  void fit({required double heightLimit, required double floorHeight}) {
    if (heightLimit == _heightLimit && floorHeight == _floorHeight) return;
    _heightLimit = heightLimit;
    _floorHeight = floorHeight;
    _isStale = true;
  }

  SceneLight get light => _light;

  /// ARGB colours of every point, on the side its normal points to.
  Int32List get front => _front;

  /// ARGB colours of every point, on the other side.
  Int32List get back => _back;

  bool _isStale = true;
  bool _isTracing = false;
  bool _isDisposed = false;

  /// Rebuilt only when read, so several changes within one frame cost no more
  /// than one.
  SceneMesh get mesh {
    if (_isStale) {
      _isStale = false;
      _mesh = SceneMesh(
        [
          for (final item in _model.items)
            if (item.isDrawn) item.equation!,
        ],
        MeshContext(
          values: _model.values,
          zoom: _zoom.value,
          turns: _model.turns,
          heightLimit: _heightLimit,
        ),
      );
      // Keep the old light until the new one is ready, so nothing flashes.
      if (_light.sun.length != _mesh.vertexCount) {
        final old = _light;
        _light = SceneLight(_mesh.vertexCount)
          ..floorSun.setAll(0, old.floorSun)
          ..floorSky.setAll(0, old.floorSky);
      }
      _colour();
      _trace();
    }
    return _mesh;
  }

  void _update() {
    if (_model.space != GraphSpace.solid) return;
    _isStale = true;
    notifyListeners();
  }

  Future<void> _trace() async {
    if (_isTracing) return;
    _isTracing = true;
    // Zooming changes the mesh again while light is being traced.
    SceneMesh traced;
    do {
      traced = _mesh;
      final light = await compute(traceLight, (
        positions: traced.positions,
        normals: traced.normals,
        triangles: traced.triangles,
        floorHeight: _floorHeight,
      ));
      if (_isDisposed) return;
      if (light.sun.length == _mesh.vertexCount) {
        _light = light;
        _colour();
        notifyListeners();
      }
    } while (!identical(traced, _mesh));
    _isTracing = false;
  }

  void _colour() {
    final count = _mesh.vertexCount;
    final positions = _mesh.positions;
    final normals = _mesh.normals;
    final speeds = _mesh.speeds;
    final opacities = _mesh.opacities;
    final hasColour = _model.options.contains(GraphOption.colour);
    final hasShadow = _model.options.contains(GraphOption.shadow);
    _front = Int32List(count);
    _back = Int32List(count);
    for (var k = 0; k < count; k++) {
      final up = normals[k * 3 + 2];
      final facing =
          normals[k * 3] * sunDirection.x +
          normals[k * 3 + 1] * sunDirection.y +
          up * sunDirection.z;
      final shade = hasColour ? _Shading.shadeAt(speeds[k]) : _Shading.plain;
      final sky = hasShadow ? _light.sky[k] : 1.0;
      // Even a point in full shadow keeps some light, so colours stay clear.
      final sun = hasShadow ? 0.3 + 0.7 * _light.sun[k] : 1.0;
      final alpha = _alphaAt(
        positions[k * 3],
        positions[k * 3 + 1],
        positions[k * 3 + 2],
        opacities[k],
      );
      double sunOn(double facing) =>
          math.max(0, 0.35 + 0.65 * facing) * (facing > 0 ? sun : 0.5);
      _front[k] = _Shading.lit(shade, alpha, up, sky, sunOn(facing));
      _back[k] = _Shading.lit(shade, alpha, -up, sky, sunOn(-facing));
    }
  }

  /// Graphs fade out towards the edge of the scene instead of ending there.
  int _alphaAt(double x, double y, double z, double opacity) {
    final distance = math.sqrt(x * x + y * y);
    final sides = (Scene.extent - distance) / 2.5;
    final ends = (_heightLimit - z.abs()) / 1.2;
    return (math.min(sides, ends).clamp(0.0, 1.0) * opacity * 255).round();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _model.removeListener(_update);
    _zoom.removeListener(_update);
    super.dispose();
  }
}
