import 'dart:math' as math;
import 'dart:typed_data';

import 'scene_mesh.dart';

typedef Direction = ({double x, double y, double z});

Direction unit(double x, double y, double z) {
  final length = math.sqrt(x * x + y * y + z * z);
  return (x: x / length, y: y / length, z: z / length);
}

final Direction sunDirection = unit(0.5, -0.42, 0.9);

final List<Direction> _skyDirections = [
  for (var i = 0; i < 6; i++)
    () {
      final up = 0.35 + 0.55 * i / 5;
      final out = math.sqrt(1 - up * up);
      return (x: math.cos(i * 2.4) * out, y: math.sin(i * 2.4) * out, z: up);
    }(),
];

/// How much light reaches each point, from 0 (none) to 1.
class SceneLight {
  SceneLight(int points)
    : sun = _filled(points, 1),
      sky = _filled(points, 0.9),
      floorSun = _filled(Scene.floorPoints * Scene.floorPoints, 1),
      floorSky = _filled(Scene.floorPoints * Scene.floorPoints, 1);

  static Float32List _filled(int length, double value) =>
      Float32List(length)..fillRange(0, length, value);

  /// Direct light. Low values are in shadow.
  final Float32List sun;

  /// Ambient light. Low values are in dips and under the graph.
  final Float32List sky;
  final Float32List floorSun;
  final Float32List floorSky;
}

typedef LightRequest = ({
  Float32List positions,
  Float32List normals,
  Int32List triangles,
  double floorHeight,
});

/// Lights a whole scene. Runs in the background because it is too slow for one
/// frame.
SceneLight traceLight(LightRequest request) {
  final (:positions, :normals, :triangles, :floorHeight) = request;
  final count = positions.length ~/ 3;
  final light = SceneLight(count)
    ..sky.fillRange(0, count, 0)
    ..floorSky.fillRange(0, _floorCount, 0);

  void addFrom(
    Direction direction,
    int blur,
    double share,
    Float32List onPoints,
    Float32List onFloor,
  ) {
    final map = _ShadowMap(direction)..draw(positions, triangles);
    for (var k = 0; k < count; k++) {
      final (nx, ny, nz) = (
        normals[k * 3],
        normals[k * 3 + 1],
        normals[k * 3 + 2],
      );
      // Start on the lit side, so a surface does not shade itself.
      final facing = nx * direction.x + ny * direction.y + nz * direction.z >= 0
          ? 0.15
          : -0.15;
      onPoints[k] +=
          share *
          map.openShare(
            positions[k * 3] + nx * facing,
            positions[k * 3 + 1] + ny * facing,
            positions[k * 3 + 2] + nz * facing,
            blur,
          );
    }
    for (var k = 0; k < onFloor.length; k++) {
      onFloor[k] +=
          share *
          map.openShare(
            Scene.floorCoordinate(k % Scene.floorPoints),
            Scene.floorCoordinate(k ~/ Scene.floorPoints),
            floorHeight,
            blur + 1,
          );
    }
  }

  light.sun.fillRange(0, count, 0);
  light.floorSun.fillRange(0, _floorCount, 0);
  addFrom(sunDirection, 1, 1, light.sun, light.floorSun);
  for (final direction in _skyDirections) {
    addFrom(direction, 0, 1 / _skyDirections.length, light.sky, light.floorSky);
  }
  for (var k = 0; k < count; k++) {
    light.sky[k] = 0.5 + 0.5 * light.sky[k];
  }
  for (var k = 0; k < _floorCount; k++) {
    light.floorSun[k] = 0.25 + 0.75 * light.floorSun[k];
    light.floorSky[k] = 0.6 + 0.4 * light.floorSky[k];
  }
  return light;
}

const int _floorCount = Scene.floorPoints * Scene.floorPoints;

/// The scene seen from a light: for each spot, how close the nearest graph is.
/// Anything behind that is in shadow.
class _ShadowMap {
  _ShadowMap(this._direction) {
    final flat = math.sqrt(
      _direction.x * _direction.x + _direction.y * _direction.y,
    );
    _right = flat < 1e-6
        ? (x: 1, y: 0, z: 0)
        : (x: -_direction.y / flat, y: _direction.x / flat, z: 0);
    _up = (
      x: _direction.y * _right.z - _direction.z * _right.y,
      y: _direction.z * _right.x - _direction.x * _right.z,
      z: _direction.x * _right.y - _direction.y * _right.x,
    );
  }

  static const int _size = 200;
  static const double _reach = 20;
  static const double _perUnit = _size / (2 * _reach);

  final Direction _direction;
  late final Direction _right;
  late final Direction _up;
  final Float32List _nearest = Float32List(_size * _size)
    ..fillRange(0, _size * _size, double.negativeInfinity);

  double _column(double x, double y, double z) =>
      (x * _right.x + y * _right.y + z * _right.z + _reach) * _perUnit;
  double _row(double x, double y, double z) =>
      (x * _up.x + y * _up.y + z * _up.z + _reach) * _perUnit;
  double _height(double x, double y, double z) =>
      x * _direction.x + y * _direction.y + z * _direction.z;

  void draw(Float32List positions, Int32List triangles) {
    final count = positions.length ~/ 3;
    final columns = Float32List(count);
    final rows = Float32List(count);
    final heights = Float32List(count);
    for (var k = 0; k < count; k++) {
      final (x, y, z) = (
        positions[k * 3],
        positions[k * 3 + 1],
        positions[k * 3 + 2],
      );
      columns[k] = _column(x, y, z);
      rows[k] = _row(x, y, z);
      heights[k] = _height(x, y, z);
    }
    for (var i = 0; i < triangles.length; i += 3) {
      final (a, b, c) = (triangles[i], triangles[i + 1], triangles[i + 2]);
      final (ax, ay) = (columns[a], rows[a]);
      final (bx, by) = (columns[b] - ax, rows[b] - ay);
      final (cx, cy) = (columns[c] - ax, rows[c] - ay);
      final area = bx * cy - by * cx;
      if (area.abs() < 1e-9) continue;
      final left = math.max(0, (ax + math.min(0, math.min(bx, cx))).floor());
      final right = math.min(
        _size - 1,
        (ax + math.max(0, math.max(bx, cx))).ceil(),
      );
      final top = math.max(0, (ay + math.min(0, math.min(by, cy))).floor());
      final bottom = math.min(
        _size - 1,
        (ay + math.max(0, math.max(by, cy))).ceil(),
      );
      for (var row = top; row <= bottom; row++) {
        for (var column = left; column <= right; column++) {
          final x = column + 0.5 - ax;
          final y = row + 0.5 - ay;
          final u = (x * cy - y * cx) / area;
          final v = (y * bx - x * by) / area;
          // A little slack closes the seams between triangles.
          if (u < -0.02 || v < -0.02 || u + v > 1.02) continue;
          final height =
              heights[a] +
              u * (heights[b] - heights[a]) +
              v * (heights[c] - heights[a]);
          final spot = row * _size + column;
          if (height > _nearest[spot]) _nearest[spot] = height;
        }
      }
    }
  }

  /// Share of the spots around a point that the light reaches. A larger [blur]
  /// gives softer shadows.
  double openShare(double x, double y, double z, int blur) {
    const slack = 0.22;
    final column = _column(x, y, z).floor();
    final row = _row(x, y, z).floor();
    final height = _height(x, y, z) + slack;
    var open = 0;
    var total = 0;
    for (var dr = -blur; dr <= blur; dr++) {
      for (var dc = -blur; dc <= blur; dc++) {
        total++;
        final (r, c) = (row + dr, column + dc);
        final isOutside = r < 0 || c < 0 || r >= _size || c >= _size;
        if (isOutside || _nearest[r * _size + c] <= height) open++;
      }
    }
    return open / total;
  }
}
