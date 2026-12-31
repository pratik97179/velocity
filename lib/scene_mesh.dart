import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'contours.dart';
import 'equation.dart';
import 'palette.dart';
import 'plane_painter.dart';

/// Size of the 3D scene, in scene units. Zooming sets how much of the graph fits
/// into it.
abstract final class Scene {
  /// Graphs cover -extent to extent in x and y, and fade out before the edge.
  static const double extent = 10;
  static const double cell = 0.25;
  static const int cells = 80;
  static const int cellsPerUnit = 4;

  static const double floorExtent = 16;
  static const int floorCells = 60;
  static const int floorPoints = floorCells + 1;

  static double floorCoordinate(int index) =>
      -floorExtent + index * 2 * floorExtent / floorCells;
}

/// Everything drawn in 3D, as triangles that share their corner points.
class SceneMesh {
  SceneMesh(List<Equation> equations, this._context) {
    for (final equation in equations) {
      final firstVertex = vertexCount;
      final firstTriangle = _triangles.length;
      switch (equation.kind) {
        case EquationKind.surface:
          _addSurface(equation);
        case EquationKind.solid:
          _addSolid(equation);
        case EquationKind.implicit:
          _addRelation(equation);
        case EquationKind.yOfX || EquationKind.xOfY || EquationKind.rOfTheta:
          _addCurve(equation);
      }
      _finish(equation, firstVertex, firstTriangle);
    }
  }

  final MeshContext _context;

  final _Floats _positions = _Floats();
  final _Floats _normals = _Floats();
  final _Floats _speeds = _Floats();
  final _Ints _triangles = _Ints();
  final _Ints _lines = _Ints();
  final _Floats _opacities = _Floats();
  final _Ints _curves = _Ints();

  int get vertexCount => _positions.length ~/ 3;

  /// x, y and z of every point.
  Float32List get positions => _positions.view;

  /// Direction each point faces, on the side its triangles wind around.
  Float32List get normals => _normals.view;

  /// Colour position of every point, from 0 (slow or flat) to 1.
  Float32List get speeds => _speeds.view;

  /// Three points per triangle.
  Int32List get triangles => _triangles.view;

  /// Two points per grid line on a surface.
  Int32List get lines => _lines.view;

  /// Two points per piece of a curve at z = 0, drawn as a bold line.
  Int32List get curves => _curves.view;

  Float32List get opacities => _opacities.view;

  double get _limit => _context.heightLimit;

  int _addVertex(
    double x,
    double y,
    double z, {
    double speed = 0,
    double opacity = 1,
  }) {
    _positions
      ..add(x)
      ..add(y)
      ..add(z);
    _normals
      ..add(0)
      ..add(0)
      ..add(0);
    _speeds.add(speed);
    _opacities.add(opacity);
    return vertexCount - 1;
  }

  void _addTriangle(int a, int b, int c) => _triangles
    ..add(a)
    ..add(b)
    ..add(c);

  void _addLine(int a, int b) => _lines
    ..add(a)
    ..add(b);

  /// z = f(x, y)
  void _addSurface(Equation equation) {
    const points = Scene.cells + 1;
    final values = _context.values;
    final zoom = _context.zoom;
    final x = variableIndex('x');
    final y = variableIndex('y');
    final first = vertexCount;
    final heights = Float64List(points * points);
    for (var j = 0; j < points; j++) {
      for (var i = 0; i < points; i++) {
        final atX = -Scene.extent + i * Scene.cell;
        final atY = -Scene.extent + j * Scene.cell;
        values[x] = atX / zoom;
        values[y] = atY / zoom;
        final height = equation.evaluate(values) * zoom;
        heights[j * points + i] = height;
        final isShown = height.isFinite && height.abs() <= _limit * 2;
        _addVertex(atX, atY, isShown ? height : 0);
      }
    }
    for (var j = 0; j < Scene.cells; j++) {
      for (var i = 0; i < Scene.cells; i++) {
        final a = j * points + i;
        final (b, c, d) = (a + 1, a + points, a + points + 1);
        final low = math.min(
          math.min(heights[a], heights[b]),
          math.min(heights[c], heights[d]),
        );
        final high = math.max(
          math.max(heights[a], heights[b]),
          math.max(heights[c], heights[d]),
        );
        // A jump this large within one cell is a break, as in tan(x).
        final isShown =
            low >= -_limit && high <= _limit && high - low <= _limit;
        if (!isShown) continue;
        _addTriangle(first + a, first + b, first + c);
        _addTriangle(first + b, first + d, first + c);
        if (i % Scene.cellsPerUnit == 0) _addLine(first + a, first + c);
        if (j % Scene.cellsPerUnit == 0) _addLine(first + a, first + b);
      }
    }
  }

  /// A curve in x and y holds for every z, so in space it is an upright sheet.
  void _addCurve(Equation equation) {
    final zoom = _context.zoom;
    final reach = Scene.extent / zoom;
    final curve = PlaneCurve.of(
      equation,
      _context.values,
      bounds: Rect.fromCircle(center: Offset.zero, radius: reach),
      turns: _context.turns,
    )!;
    final samples = equation.kind == EquationKind.rOfTheta
        ? (160 * _context.turns).clamp(160, 700).round()
        : 200;
    final inputs = [
      for (var i = 0; i <= samples; i++) curve.inputAt(i / samples),
    ];
    final speeds = [for (final input in inputs) curve.speedAt(input)];
    final scale = SpeedScale(speeds);
    final sheet = _Sheet(this);
    for (var i = 0; i < samples; i++) {
      final from = curve.pointAt(inputs[i]) * zoom;
      final to = curve.pointAt(inputs[i + 1]) * zoom;
      if (!from.isFinite || !to.isFinite) continue;
      if ((to - from).distance > 1 &&
          curve.jumpsBetween(inputs[i], inputs[i + 1])) {
        continue;
      }
      sheet.add(from, to, scale(speeds[i]), scale(speeds[i + 1]));
    }
  }

  /// Any relation between x and y, also as an upright sheet.
  void _addRelation(Equation equation) {
    final values = _context.values;
    final x = variableIndex('x');
    final y = variableIndex('y');
    final sheet = _Sheet(this);
    ContourGrid(Scene.cells, Scene.cells, (column, row) {
      values[x] = (-Scene.extent + column * Scene.cell) / _context.zoom;
      values[y] = (-Scene.extent + row * Scene.cell) / _context.zoom;
      return equation.evaluate(values);
    }).trace(0, (from, to) {
      const corner = Offset(-Scene.extent, -Scene.extent);
      sheet.add(corner + from * Scene.cell, corner + to * Scene.cell, 0, 0);
    });
  }

  /// Any relation between x, y and z, using surface nets: one point in every
  /// cell the shape passes through, joined across the cell edges it crosses.
  void _addSolid(Equation equation) {
    const perBlock = Scene.cellsPerUnit;
    const maxCells = 24000;
    final values = _context.values;
    final zoom = _context.zoom;
    final x = variableIndex('x');
    final y = variableIndex('y');
    final z = variableIndex('z');
    final halfHeight = _limit.ceil();
    const wide = Scene.cells;
    final tall = halfHeight * 2 * perBlock;
    const blocksWide = wide ~/ perBlock;
    final blocksTall = halfHeight * 2;

    double at(double i, double j, double k) {
      values[x] = (-Scene.extent + i * Scene.cell) / zoom;
      values[y] = (-Scene.extent + j * Scene.cell) / zoom;
      values[z] = (-halfHeight + k * Scene.cell) / zoom;
      return equation.evaluate(values);
    }

    int cellKey(int i, int j, int k) => (k * wide + j) * wide + i;
    int blockKey(int i, int j, int k) => (k * blocksWide + j) * blocksWide + i;

    // Search with coarse blocks first, then follow the shape from block to
    // block, because checking every small cell would be far too slow.
    final queue = <(int, int, int)>[];
    final seen = Uint8List(blocksWide * blocksWide * blocksTall);
    void visit(int i, int j, int k) {
      if (i < 0 || j < 0 || k < 0) return;
      if (i >= blocksWide || j >= blocksWide || k >= blocksTall) return;
      final key = blockKey(i, j, k);
      if (seen[key] == 1) return;
      seen[key] = 1;
      queue.add((i, j, k));
    }

    const side = blocksWide + 1;
    final coarse = Float64List(side * side * (blocksTall + 1));
    for (var n = 0; n < coarse.length; n++) {
      coarse[n] = at(
        (n % side) * perBlock.toDouble(),
        (n ~/ side % side) * perBlock.toDouble(),
        (n ~/ (side * side)) * perBlock.toDouble(),
      );
    }
    for (var k = 0; k < blocksTall; k++) {
      for (var j = 0; j < blocksWide; j++) {
        for (var i = 0; i < blocksWide; i++) {
          final n = (k * side + j) * side + i;
          var above = 0;
          for (final corner in [
            n,
            n + 1,
            n + side,
            n + side + 1,
            n + side * side,
            n + side * side + 1,
            n + side * side + side,
            n + side * side + side + 1,
          ]) {
            if (coarse[corner] > 0) above++;
          }
          final middle = at(
            (i + 0.5) * perBlock,
            (j + 0.5) * perBlock,
            (k + 0.5) * perBlock,
          );
          if (middle > 0) above++;
          if (above > 0 && above < 9) visit(i, j, k);
        }
      }
    }

    final vertexOf = <int, int>{};
    final edges = <(int, int, int, int, bool)>[];
    const points = perBlock + 1;
    final fine = Float64List(points * points * points);
    int fineIndex(int i, int j, int k) => (k * points + j) * points + i;

    for (var next = 0; next < queue.length; next++) {
      if (vertexOf.length > maxCells) break;
      final (blockI, blockJ, blockK) = queue[next];
      final (baseI, baseJ, baseK) = (
        blockI * perBlock,
        blockJ * perBlock,
        blockK * perBlock,
      );
      for (var n = 0; n < fine.length; n++) {
        fine[n] = at(
          (baseI + n % points).toDouble(),
          (baseJ + n ~/ points % points).toDouble(),
          (baseK + n ~/ (points * points)).toDouble(),
        );
      }

      for (var k = 0; k < perBlock; k++) {
        for (var j = 0; j < perBlock; j++) {
          for (var i = 0; i < perBlock; i++) {
            var crossings = 0;
            var (sumX, sumY, sumZ) = (0.0, 0.0, 0.0);
            void edge(
              int fromI,
              int fromJ,
              int fromK,
              int axis, {
              required bool isOwn,
            }) {
              final (toI, toJ, toK) = (
                fromI + (axis == 0 ? 1 : 0),
                fromJ + (axis == 1 ? 1 : 0),
                fromK + (axis == 2 ? 1 : 0),
              );
              final from = fine[fineIndex(fromI, fromJ, fromK)];
              final to = fine[fineIndex(toI, toJ, toK)];
              if (!from.isFinite || !to.isFinite) return;
              if ((from > 0) == (to > 0)) return;
              final share = from / (from - to);
              final atI = baseI + fromI + (toI - fromI) * share;
              final atJ = baseJ + fromJ + (toJ - fromJ) * share;
              final atK = baseK + fromK + (toK - fromK) * share;
              // The sign also flips at a break, but there it is not near 0.
              if (at(atI, atJ, atK).abs() > math.max(from.abs(), to.abs())) {
                return;
              }
              crossings++;
              sumX += atI;
              sumY += atJ;
              sumZ += atK;
              if (isOwn) {
                edges.add((baseI + i, baseJ + j, baseK + k, axis, from > 0));
              }
            }

            for (var axis = 0; axis < 3; axis++) {
              for (var side = 0; side < 4; side++) {
                final (p, q) = (side & 1, side >> 1);
                final (di, dj, dk) = switch (axis) {
                  0 => (0, p, q),
                  1 => (p, 0, q),
                  _ => (p, q, 0),
                };
                edge(i + di, j + dj, k + dk, axis, isOwn: side == 0);
              }
            }
            if (crossings == 0) continue;
            vertexOf[cellKey(baseI + i, baseJ + j, baseK + k)] = _addVertex(
              -Scene.extent + sumX / crossings * Scene.cell,
              -Scene.extent + sumY / crossings * Scene.cell,
              -halfHeight + sumZ / crossings * Scene.cell,
            );
            // Keep following the shape into the neighbouring blocks.
            if (i == 0) visit(blockI - 1, blockJ, blockK);
            if (j == 0) visit(blockI, blockJ - 1, blockK);
            if (k == 0) visit(blockI, blockJ, blockK - 1);
            if (i == perBlock - 1) visit(blockI + 1, blockJ, blockK);
            if (j == perBlock - 1) visit(blockI, blockJ + 1, blockK);
            if (k == perBlock - 1) visit(blockI, blockJ, blockK + 1);
          }
        }
      }
    }

    for (final (i, j, k, axis, startsHigh) in edges) {
      if (axis != 0 && i == 0 || axis != 1 && j == 0 || axis != 2 && k == 0) {
        continue;
      }
      if (k >= tall) continue;
      // The four cells around the edge, in order.
      final around = switch (axis) {
        0 => [(i, j, k), (i, j - 1, k), (i, j - 1, k - 1), (i, j, k - 1)],
        1 => [(i, j, k), (i, j, k - 1), (i - 1, j, k - 1), (i - 1, j, k)],
        _ => [(i, j, k), (i - 1, j, k), (i - 1, j - 1, k), (i, j - 1, k)],
      };
      final corners = [
        for (final (ci, cj, ck) in around) ?vertexOf[cellKey(ci, cj, ck)],
      ];
      if (corners.length < 4) continue;
      final [a, b, c, d] = startsHigh ? corners : corners.reversed.toList();
      _addTriangle(a, b, c);
      _addTriangle(a, c, d);
    }
  }

  /// Works out normals, and colours by steepness where there is no speed.
  void _finish(Equation equation, int firstVertex, int firstTriangle) {
    final p = _positions.view;
    final n = _normals.view;
    final t = _triangles.view;
    for (var i = firstTriangle; i < t.length; i += 3) {
      final (a, b, c) = (t[i] * 3, t[i + 1] * 3, t[i + 2] * 3);
      final (ux, uy, uz) = (
        p[b] - p[a],
        p[b + 1] - p[a + 1],
        p[b + 2] - p[a + 2],
      );
      final (vx, vy, vz) = (
        p[c] - p[a],
        p[c + 1] - p[a + 1],
        p[c + 2] - p[a + 2],
      );
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
      for (final corner in [a, b, c]) {
        n[corner] += nx;
        n[corner + 1] += ny;
        n[corner + 2] += nz;
      }
    }
    for (var k = firstVertex; k < vertexCount; k++) {
      final (x, y, z) = (n[k * 3], n[k * 3 + 1], n[k * 3 + 2]);
      final length = math.sqrt(x * x + y * y + z * z);
      if (length == 0) continue;
      n[k * 3] = x / length;
      n[k * 3 + 1] = y / length;
      n[k * 3 + 2] = z / length;
    }

    final speeds = _speeds.view;
    if (equation.kind == EquationKind.solid) {
      for (var k = firstVertex; k < vertexCount; k++) {
        final upright = n[k * 3 + 2].abs().clamp(0.0, 1.0);
        speeds[k] = math.acos(upright) / (math.pi / 2);
      }
    } else if (equation.kind == EquationKind.surface) {
      double steepnessAt(int k) {
        final up = n[k * 3 + 2];
        return up > 0 ? math.sqrt(1 / (up * up) - 1) : double.nan;
      }

      // A fifth of the points is plenty to find the flattest and steepest.
      final scale = SpeedScale([
        for (var k = firstVertex; k < vertexCount; k += 5) steepnessAt(k),
      ]);
      for (var k = firstVertex; k < vertexCount; k++) {
        speeds[k] = scale(steepnessAt(k));
      }
    }
  }
}

/// What a [SceneMesh] is built from, besides the equations.
class MeshContext {
  const MeshContext({
    required this.values,
    required this.zoom,
    required this.turns,
    required this.heightLimit,
  });

  final Values values;

  /// Scene units per graph unit.
  final double zoom;
  final double turns;

  /// Graphs are cut off this far above and below z = 0.
  final double heightLimit;
}

/// Builds an upright sheet from the segments of a curve.
class _Sheet {
  _Sheet(this._mesh);

  final SceneMesh _mesh;

  /// Bottom point of the column at each place, so segments share their ends.
  final Map<(int, int), int> _columns = {};
  int _count = 0;

  /// An even number, so that one row of points lies at z = 0.
  late final int _rows = _mesh._limit.ceil() * 2;

  /// Sheets are tall, so they let through what is behind them.
  static const double _opacity = 0.45;

  void add(Offset from, Offset to, double fromSpeed, double toSpeed) {
    final clipped = _clip(from, to);
    if (clipped == null) return;
    final (start, end) = clipped;
    final a = _column(Offset.lerp(from, to, start)!, fromSpeed);
    final b = _column(Offset.lerp(from, to, end)!, toSpeed);
    if (a == b) return;
    for (var row = 0; row < _rows; row++) {
      _mesh
        .._addTriangle(a + row, b + row, a + row + 1)
        .._addTriangle(b + row, b + row + 1, a + row + 1)
        .._addLine(a + row, b + row);
      if (_count % 8 == 0) _mesh._addLine(a + row, a + row + 1);
    }
    _mesh._curves
      ..add(a + _rows ~/ 2)
      ..add(b + _rows ~/ 2);
    _count++;
  }

  int _column(Offset at, double speed) =>
      _columns.putIfAbsent(((at.dx * 1e4).round(), (at.dy * 1e4).round()), () {
        final first = _mesh.vertexCount;
        for (var row = 0; row <= _rows; row++) {
          final z = -_mesh._limit + row * 2 * _mesh._limit / _rows;
          _mesh._addVertex(at.dx, at.dy, z, speed: speed, opacity: _opacity);
        }
        return first;
      });

  /// The part of a segment inside the scene, as shares of its length.
  static (double, double)? _clip(Offset from, Offset to) {
    var (start, end) = (0.0, 1.0);
    for (final (at, along) in [
      (from.dx, to.dx - from.dx),
      (from.dy, to.dy - from.dy),
    ]) {
      if (along == 0) {
        if (at.abs() > Scene.extent) return null;
        continue;
      }
      final a = (-Scene.extent - at) / along;
      final b = (Scene.extent - at) / along;
      start = math.max(start, math.min(a, b));
      end = math.min(end, math.max(a, b));
    }
    return start < end ? (start, end) : null;
  }
}

/// A growing list of floats without a separate object for each number.
class _Floats {
  Float32List _data = Float32List(4096);
  int length = 0;

  Float32List get view => Float32List.sublistView(_data, 0, length);

  void add(double value) {
    if (length == _data.length) {
      _data = Float32List(length * 2)..setAll(0, _data);
    }
    _data[length++] = value;
  }
}

/// A growing list of whole numbers.
class _Ints {
  Int32List _data = Int32List(4096);
  int length = 0;

  Int32List get view => Int32List.sublistView(_data, 0, length);

  void add(int value) {
    if (length == _data.length) {
      _data = Int32List(length * 2)..setAll(0, _data);
    }
    _data[length++] = value;
  }
}
