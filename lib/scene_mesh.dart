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
}

/// How finely graphs are sampled.
enum SceneDetail {
  /// Quick to build and draw, for a scene that moves.
  light(cellsPerUnit: 2, maxLines: 85, maxPoints: 24000),

  /// For a scene at rest.
  full(cellsPerUnit: 4, maxLines: 170, maxPoints: 120000);

  const SceneDetail({
    required this.cellsPerUnit,
    required this.maxLines,
    required this.maxPoints,
  });

  final int cellsPerUnit;

  /// Most grid lines along one side of a surface.
  final int maxLines;

  /// Shapes with more points than this are cut off, so they fit in memory.
  final int maxPoints;

  double get cell => 1 / cellsPerUnit;

  /// Cells along one side of the scene.
  int get cells => 2 * Scene.extent.toInt() * cellsPerUnit;
}

/// Everything drawn in 3D, as triangles that share their corner points.
class SceneMesh {
  /// [solids] has the parts of each equation that is a solid shape.
  SceneMesh(
    List<Equation> equations,
    this._context, {
    required Map<Equation, List<SolidPart>> solids,
  }) {
    for (final equation in equations) {
      final firstVertex = vertexCount;
      final firstTriangle = _triangles.length;
      switch (equation.kind) {
        case EquationKind.surface:
          _addSurface(equation);
        case EquationKind.solid:
          _addSolid(solids[equation]!);
        case EquationKind.implicit:
          _addRelation(equation);
        case EquationKind.yOfX || EquationKind.xOfY || EquationKind.rOfTheta:
          _addCurve(equation);
      }
      _finish(equation, firstVertex, firstTriangle);
      vertexEnds.add(vertexCount);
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

  /// For each equation, the number of points up to and including its own.
  final List<int> vertexEnds = [];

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
  void _addSurface(Equation equation) =>
      _SurfaceBuilder(this, equation).build();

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
    final detail = _context.detail;
    final cell = detail.cell;
    ContourGrid(detail.cells, detail.cells, (column, row) {
      values[x] = (-Scene.extent + column * cell) / _context.zoom;
      values[y] = (-Scene.extent + row * cell) / _context.zoom;
      return equation.evaluate(values);
    }).trace(0, (from, to) {
      const corner = Offset(-Scene.extent, -Scene.extent);
      sheet.add(corner + from * cell, corner + to * cell, 0, 0);
    });
  }

  /// Any relation between x, y and z, from the [parts] that [findSolid] found.
  void _addSolid(List<SolidPart> parts) {
    final detail = _context.detail;
    final wide = detail.cells;
    final tall = _limit.ceil() * 2 * detail.cellsPerUnit;
    final vertexOf = Int32List(wide * wide * tall)
      ..fillRange(0, wide * wide * tall, -1);
    final firstVertex = vertexCount;
    for (final part in parts) {
      for (final (n, cell) in part.cells.indexed) {
        if (vertexCount - firstVertex > detail.maxPoints) break;
        vertexOf[cell] = _addVertex(
          part.points[n * 3],
          part.points[n * 3 + 1],
          part.points[n * 3 + 2],
        );
      }
    }

    // Steps to the cells around an edge along each axis, in order.
    final (x, y, z) = (1, wide, wide * wide);
    final around = [
      [0, -y, -y - z, -z],
      [0, -z, -x - z, -x],
      [0, -x, -x - y, -y],
    ];
    for (final part in parts) {
      for (final edge in part.edges) {
        final cell = edge ~/ 6;
        final axis = edge % 6 ~/ 2;
        final (i, j, k) = (cell % wide, cell ~/ wide % wide, cell ~/ z);
        if (axis != 0 && i == 0 || axis != 1 && j == 0 || axis != 2 && k == 0) {
          continue;
        }
        final [p, q, r, s] = around[axis];
        final a = vertexOf[cell + p];
        final b = vertexOf[cell + q];
        final c = vertexOf[cell + r];
        final d = vertexOf[cell + s];
        if (a < 0 || b < 0 || c < 0 || d < 0) continue;
        if (edge.isOdd) {
          _addTriangle(a, b, c);
          _addTriangle(a, c, d);
        } else {
          _addTriangle(d, c, b);
          _addTriangle(d, b, a);
        }
      }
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
        // An angle, so near-vertical spots do not use up all the colours.
        return up > 0 ? math.acos(math.min(up, 1)) : double.nan;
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

/// Some layers of blocks in which to look for a solid shape.
typedef SolidJob = ({
  String source,
  MeshContext context,
  int firstLayer,
  int endLayer,

  /// Blocks the shape runs into, or null to search all of them.
  List<int>? seeds,

  /// Blocks that were looked at before.
  Set<int>? seen,
});

/// What [findSolid] found in its layers.
class SolidPart {
  const SolidPart(this.cells, this.points, this.edges, this.seen, this.outside);

  /// Blocks from the bottom to the top of the scene.
  static int layersOf(MeshContext context) => context.heightLimit.ceil() * 2;

  /// Cells the shape passes through, and x, y and z of the point in each.
  final Int32List cells;
  final Float32List points;

  /// Cell edges the shape crosses: 6 * cell + 2 * axis, and 1 more where the
  /// value starts high.
  final Int32List edges;

  final Set<int> seen;

  /// Blocks in other layers that the shape runs into.
  final Set<int> outside;
}

/// Looks for any relation between x, y and z, using surface nets: one point in
/// every cell the shape passes through, joined across the cell edges it crosses.
SolidPart findSolid(SolidJob job) {
  final context = job.context;
  final equation = Equation.parse(job.source);
  final detail = context.detail;
  final perBlock = detail.cellsPerUnit;
  final cell = detail.cell;
  final values = context.values;
  final zoom = context.zoom;
  final x = variableIndex('x');
  final y = variableIndex('y');
  final z = variableIndex('z');
  final halfHeight = context.heightLimit.ceil();
  final wide = detail.cells;
  final blocksWide = wide ~/ perBlock;
  final blocksTall = halfHeight * 2;

  double at(double i, double j, double k) {
    values[x] = (-Scene.extent + i * cell) / zoom;
    values[y] = (-Scene.extent + j * cell) / zoom;
    values[z] = (-halfHeight + k * cell) / zoom;
    return equation.evaluate(values);
  }

  int cellKey(int i, int j, int k) => (k * wide + j) * wide + i;
  int blockKey(int i, int j, int k) => (k * blocksWide + j) * blocksWide + i;

  // Search with coarse blocks first, then follow the shape from block to
  // block, because checking every small cell would be far too slow.
  final queue = <(int, int, int)>[];
  final seen = {...?job.seen};
  final outside = <int>{};
  void visit(int i, int j, int k) {
    if (i < 0 || j < 0 || k < 0) return;
    if (i >= blocksWide || j >= blocksWide || k >= blocksTall) return;
    final key = blockKey(i, j, k);
    if (k < job.firstLayer || k >= job.endLayer) {
      outside.add(key);
    } else if (seen.add(key)) {
      queue.add((i, j, k));
    }
  }

  void search() {
    final side = blocksWide + 1;
    final coarse = Float64List(
      side * side * (job.endLayer - job.firstLayer + 1),
    );
    for (var n = 0; n < coarse.length; n++) {
      coarse[n] = at(
        (n % side) * perBlock.toDouble(),
        (n ~/ side % side) * perBlock.toDouble(),
        (job.firstLayer + n ~/ (side * side)) * perBlock.toDouble(),
      );
    }
    for (var k = job.firstLayer; k < job.endLayer; k++) {
      for (var j = 0; j < blocksWide; j++) {
        for (var i = 0; i < blocksWide; i++) {
          final n = ((k - job.firstLayer) * side + j) * side + i;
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
  }

  final seeds = job.seeds;
  if (seeds == null) {
    search();
  } else {
    for (final key in seeds) {
      visit(
        key % blocksWide,
        key ~/ blocksWide % blocksWide,
        key ~/ (blocksWide * blocksWide),
      );
    }
  }

  final cells = _Ints();
  final found = _Floats();
  final edges = _Ints();
  final points = perBlock + 1;
  final fine = Float64List(points * points * points);
  int fineIndex(int i, int j, int k) => (k * points + j) * points + i;

  for (var next = 0; next < queue.length; next++) {
    if (cells.length > detail.maxPoints) break;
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
            double valueAt(double share) => at(
              baseI + fromI + (toI - fromI) * share,
              baseJ + fromJ + (toJ - fromJ) * share,
              baseK + fromK + (toK - fromK) * share,
            );
            final share = findCrossing(from, to, valueAt);
            if (share == null) return;
            final atI = baseI + fromI + (toI - fromI) * share;
            final atJ = baseJ + fromJ + (toJ - fromJ) * share;
            final atK = baseK + fromK + (toK - fromK) * share;
            crossings++;
            sumX += atI;
            sumY += atJ;
            sumZ += atK;
            if (isOwn) {
              edges.add(
                cellKey(baseI + i, baseJ + j, baseK + k) * 6 +
                    axis * 2 +
                    (from > 0 ? 1 : 0),
              );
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
          cells.add(cellKey(baseI + i, baseJ + j, baseK + k));
          found
            ..add(-Scene.extent + sumX / crossings * cell)
            ..add(-Scene.extent + sumY / crossings * cell)
            ..add(-halfHeight + sumZ / crossings * cell);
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
  return SolidPart(cells.view, found.view, edges.view, seen, outside);
}

/// What a [SceneMesh] is built from, besides the equations.
class MeshContext {
  const MeshContext({
    required this.values,
    required this.zoom,
    required this.turns,
    required this.heightLimit,
    required this.detail,
  });

  final Values values;

  /// Scene units per graph unit.
  final double zoom;
  final double turns;

  /// Graphs are cut off this far above and below z = 0.
  final double heightLimit;

  final SceneDetail detail;
}

/// Builds z = f(x, y) from a grid that is finer where the surface is steep, and
/// cuts it exactly where it leaves the scene, is undefined or breaks.
class _SurfaceBuilder {
  _SurfaceBuilder(this._mesh, this._equation);

  final SceneMesh _mesh;
  final Equation _equation;

  /// Grid positions along each axis, and which of them carry a mesh line.
  late Float64List _xs = _evenGrid;
  late Float64List _ys = _evenGrid;
  Float64List _heights = Float64List(0);

  /// Mesh point of each grid position, or -1 while it has none.
  Int32List _points = Int32List(0);

  /// Where the surface ends between two grid positions, by position and side.
  final Map<int, _Corner> _ends = {};

  /// Finer than this, more grid lines no longer show.
  static const double _wantedRise = 0.5;

  /// Stands in for infinite heights, so that they can be cut off like others.
  static const double _huge = 1e5;

  late final SceneDetail _detail = _mesh._context.detail;
  late final Float64List _evenGrid = Float64List.fromList([
    for (var i = 0; i <= _detail.cells; i++) -Scene.extent + i * _detail.cell,
  ]);

  late final Values _values = _mesh._context.values;
  late final double _zoom = _mesh._context.zoom;
  late final double _limit = _mesh._limit;
  static final int _x = variableIndex('x');
  static final int _y = variableIndex('y');

  double _heightAt(double x, double y) {
    _values[_x] = x / _zoom;
    _values[_y] = y / _zoom;
    final height = _equation.evaluate(_values) * _zoom;
    return height.isNaN ? height : height.clamp(-_huge, _huge);
  }

  void _sample() {
    _heights = Float64List(_xs.length * _ys.length);
    for (var j = 0, k = 0; j < _ys.length; j++) {
      for (var i = 0; i < _xs.length; i++, k++) {
        _heights[k] = _heightAt(_xs[i], _ys[j]);
      }
    }
  }

  void build() {
    _sample();
    // The second pass finds detail that was hidden inside one large cell.
    for (var pass = 0; pass < 2; pass++) {
      final width = _xs.length;
      final xs = _refined(_xs, _ys.length, (line, across) {
        return _riseBetween(across * width + line, across * width + line + 1);
      });
      final ys = _refined(_ys, width, (line, across) {
        return _riseBetween(line * width + across, (line + 1) * width + across);
      });
      if (xs.length == _xs.length && ys.length == _ys.length) break;
      _xs = xs;
      _ys = ys;
      _sample();
    }

    _points = Int32List(_heights.length)..fillRange(0, _heights.length, -1);
    for (var j = 0; j < _ys.length - 1; j++) {
      for (var i = 0; i < _xs.length - 1; i++) {
        _addCell(i, j);
      }
    }
  }

  /// How far the surface rises between two grid positions, within the scene.
  double _riseBetween(int from, int to) {
    final a = _heights[from];
    final b = _heights[to];
    if (a.isNaN || b.isNaN) return a.isNaN && b.isNaN ? 0 : _wantedRise * 2;
    return (a.clamp(-_limit, _limit) - b.clamp(-_limit, _limit)).abs();
  }

  /// Splits the gaps between [lines] in which the surface rises a lot.
  Float64List _refined(
    Float64List lines,
    int across,
    double Function(int line, int across) riseAt,
  ) {
    final parts = Int32List(lines.length - 1);
    var total = 0;
    for (var line = 0; line < parts.length; line++) {
      var rise = 0.0;
      for (var k = 0; k < across; k++) {
        rise = math.max(rise, riseAt(line, k));
      }
      final isSplittable = lines[line + 1] - lines[line] > 1e-3;
      parts[line] = isSplittable ? (rise / _wantedRise).ceil().clamp(1, 16) : 1;
      total += parts[line];
    }
    // Share out the lines when every part of the surface is steep.
    final spare = _detail.maxLines - parts.length;
    final wanted = total - parts.length;
    if (wanted > spare) {
      final share = math.max(0, spare) / wanted;
      for (var line = 0; line < parts.length; line++) {
        parts[line] = 1 + ((parts[line] - 1) * share).floor();
      }
    }
    return Float64List.fromList([
      for (var line = 0; line < parts.length; line++)
        for (var part = 0; part < parts[line]; part++)
          lines[line] + (lines[line + 1] - lines[line]) * part / parts[line],
      lines.last,
    ]);
  }

  int _point(int k) {
    if (_points[k] < 0) {
      final width = _xs.length;
      _points[k] = _mesh._addVertex(
        _xs[k % width],
        _ys[k ~/ width],
        _heights[k],
      );
    }
    return _points[k];
  }

  /// Mesh lines run along whole scene units.
  static bool _hasLine(double at) => at == at.roundToDouble();

  void _addCell(int i, int j) {
    final a = j * _xs.length + i;
    // Around the cell, counterclockwise from above.
    final corners = [a, a + 1, a + _xs.length + 1, a + _xs.length];
    var low = double.infinity;
    var high = double.negativeInfinity;
    var defined = 0;
    for (final corner in corners) {
      final height = _heights[corner];
      if (height.isNaN) continue;
      defined++;
      if (height < low) low = height;
      if (height > high) high = height;
    }
    if (defined == 0 || low > _limit || high < -_limit) return;

    if (defined == 4 && low >= -_limit && high <= _limit && high - low < 2) {
      final [p, q, r, s] = [for (final corner in corners) _point(corner)];
      _mesh
        .._addTriangle(p, q, s)
        .._addTriangle(q, r, s);
      if (_hasLine(_xs[i])) _mesh._addLine(p, s);
      if (_hasLine(_ys[j])) _mesh._addLine(p, q);
      return;
    }

    // Corners belong together when the surface runs on between them.
    final group = [0, 1, 2, 3];
    for (var side = 0; side < 4; side++) {
      final next = (side + 1) % 4;
      if (!_isJoined(corners[side], corners[next])) continue;
      final (from, to) = (group[next], group[side]);
      for (var n = 0; n < 4; n++) {
        if (group[n] == from) group[n] = to;
      }
    }
    for (var id = 0; id < 4; id++) {
      final outline = <_Corner>[];
      for (var n = 0; n < 4; n++) {
        final next = (n + 1) % 4;
        final (here, there) = (corners[n], corners[next]);
        final isIn = group[n] == id && !_heights[here].isNaN;
        final isNextIn = group[next] == id && !_heights[there].isNaN;
        if (isIn) outline.add(_cornerAt(here));
        if (isIn && !isNextIn) outline.add(_endBetween(here, there));
        if (!isIn && isNextIn) outline.add(_endBetween(there, here));
      }
      if (outline.length >= 3) _addOutline(outline, _xs[i], _ys[j]);
    }
  }

  _Corner _cornerAt(int k) => _Corner(
    _xs[k % _xs.length],
    _ys[k ~/ _xs.length],
    _heights[k],
    gridIndex: k,
  );

  /// False when the surface is undefined or jumps between two positions.
  bool _isJoined(int from, int to) {
    final (a, b) = (_heights[from], _heights[to]);
    if (a.isNaN || b.isNaN) return false;
    if ((a - b).abs() < 2) return true;
    // Halving the gap shrinks the rise of a slope, but not that of a jump.
    final end = _endBetween(from, to);
    final other = _endBetween(to, from);
    return (end.z - other.z).abs() < (a - b).abs() / 4;
  }

  /// The last point that still belongs to [from], on the way to [to].
  _Corner _endBetween(int from, int to) =>
      _ends.putIfAbsent(from * _heights.length + to, () {
        final width = _xs.length;
        var (x, y, z) = (_xs[from % width], _ys[from ~/ width], _heights[from]);
        var (farX, farY, farZ) = (
          _xs[to % width],
          _ys[to ~/ width],
          _heights[to],
        );
        for (var step = 0; step < 14; step++) {
          final middleX = (x + farX) / 2;
          final middleY = (y + farY) / 2;
          final middle = _heightAt(middleX, middleY);
          final isNear =
              !middle.isNaN &&
              (farZ.isNaN || (middle - z).abs() <= (middle - farZ).abs());
          if (isNear) {
            (x, y, z) = (middleX, middleY, middle);
          } else {
            (farX, farY, farZ) = (middleX, middleY, middle);
          }
        }
        return _Corner(x, y, z);
      });

  void _addOutline(List<_Corner> outline, double left, double bottom) {
    final shown = _cut(_cut(outline, _limit, 1), _limit, -1);
    if (shown.length < 3) return;
    final points = [for (final corner in shown) _pointOf(corner)];
    for (var n = 1; n + 1 < points.length; n++) {
      _mesh._addTriangle(points[0], points[n], points[n + 1]);
    }
    for (var n = 0; n < shown.length; n++) {
      final next = (n + 1) % shown.length;
      final (a, b) = (shown[n], shown[next]);
      final isOnLine =
          a.x == left && b.x == left && _hasLine(left) ||
          a.y == bottom && b.y == bottom && _hasLine(bottom);
      if (isOnLine) _mesh._addLine(points[n], points[next]);
    }
  }

  int _pointOf(_Corner corner) => corner.gridIndex >= 0
      ? _point(corner.gridIndex)
      : corner.point ??= _mesh._addVertex(corner.x, corner.y, corner.z);

  /// Cuts off what is above [limit], or below -limit when [sign] is -1.
  static List<_Corner> _cut(List<_Corner> outline, double limit, int sign) {
    if (outline.every((corner) => corner.z * sign <= limit)) return outline;
    final result = <_Corner>[];
    for (var n = 0; n < outline.length; n++) {
      final a = outline[n];
      final b = outline[(n + 1) % outline.length];
      final isIn = a.z * sign <= limit;
      if (isIn) result.add(a);
      if (isIn == b.z * sign <= limit) continue;
      final share = (limit * sign - a.z) / (b.z - a.z);
      result.add(
        _Corner(
          a.x + (b.x - a.x) * share,
          a.y + (b.y - a.y) * share,
          limit * sign,
        ),
      );
    }
    return result;
  }
}

/// A corner of a piece of surface.
class _Corner {
  _Corner(this.x, this.y, this.z, {this.gridIndex = -1});

  final double x;
  final double y;
  final double z;

  /// Position in the grid, or -1 for a corner made by cutting.
  final int gridIndex;

  /// Mesh point of a corner that is not in the grid, once it has one.
  int? point;
}

/// Builds an upright sheet from the segments of a curve.
class _Sheet {
  _Sheet(this._mesh);

  final SceneMesh _mesh;

  /// Bottom point of the column at each place, so segments share their ends.
  final Map<(int, int), int> _columns = {};
  int _count = 0;

  late final int _rowsPerUnit = _mesh._context.detail.cellsPerUnit ~/ 2;

  /// At full detail about half a unit each, which keeps crossings with other
  /// graphs clean. An even number, so that one row of points lies at z = 0.
  late final int _rows = _mesh._limit.ceil() * 2 * _rowsPerUnit;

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
        .._addTriangle(b + row, b + row + 1, a + row + 1);
      if (row % _rowsPerUnit == 0) _mesh._addLine(a + row, b + row);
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
