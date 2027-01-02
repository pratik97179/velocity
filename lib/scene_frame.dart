import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'equation.dart';
import 'palette.dart';
import 'scene_light.dart';
import 'scene_mesh.dart';
import 'workers.dart';

/// Everything needed to build a [SceneFrame]. Equations travel as text, because
/// a background isolate cannot share the parsed ones.
typedef SceneRequest = ({
  List<({String source, Color color})> equations,
  Values values,
  double zoom,
  double turns,
  double heightLimit,
  SceneDetail detail,

  /// Colour by speed or steepness instead of one colour per equation.
  bool showsRate,
  bool hasShadow,
});

/// A lit and coloured scene, ready to be projected and painted.
class SceneFrame {
  const SceneFrame({
    required this.zoom,
    required this.positions,
    required this.triangles,
    required this.lines,
    required this.curves,
    required this.front,
    required this.back,
  });

  static final SceneFrame empty = SceneFrame(
    zoom: 1,
    positions: Float32List(0),
    triangles: Int32List(0),
    lines: Int32List(0),
    curves: Int32List(0),
    front: Int32List(0),
    back: Int32List(0),
  );

  /// Scene units per graph unit this was built for.
  final double zoom;

  /// x, y and z of every point.
  final Float32List positions;

  /// Three points per triangle.
  final Int32List triangles;

  /// Two points per grid line, and per piece of a bold curve.
  final Int32List lines;
  final Int32List curves;

  /// ARGB colours of every point, on the side its normal points to and on the
  /// other side.
  final Int32List front;
  final Int32List back;
}

/// Samples, lights and colours a scene. This takes far longer than one frame, so
/// it runs in the background.
///
/// The work is shared among [workers]. Without them it is done here in one
/// piece, which takes less work in total.
///
/// Returns null if it [isCancelled] on the way.
Future<SceneFrame?> buildSceneFrame(
  SceneRequest request,
  Workers? workers,
  bool Function() isCancelled,
) async {
  final equations = [
    for (final (:source, color: _) in request.equations) Equation.parse(source),
  ];
  final context = MeshContext(
    values: request.values,
    zoom: request.zoom,
    turns: request.turns,
    heightLimit: request.heightLimit,
    detail: request.detail,
  );
  final solids = {
    for (final equation in equations)
      if (equation.kind == EquationKind.solid)
        equation: _findSolid(equation, context, workers, isCancelled),
  };
  await Future.wait(solids.values);
  if (isCancelled()) return null;
  final mesh = SceneMesh(
    equations,
    context,
    solids: {
      for (final MapEntry(key: equation, value: parts) in solids.entries)
        equation: await parts,
    },
  );
  final positions = mesh.positions;
  final normals = mesh.normals;
  final speeds = mesh.speeds;
  final opacities = mesh.opacities;
  SceneLight? light;
  if (request.hasShadow) {
    final scene = (
      positions: positions,
      normals: normals,
      triangles: mesh.triangles,
    );
    final lights = await Future.wait([
      for (var i = 0; i < lightCount; i++)
        if (workers == null)
          Future.value(traceLight((scene, i)))
        else
          workers.run(traceLight, (scene, i), isCancelled),
    ]);
    if (isCancelled()) return null;
    light = mixLight([for (final light in lights) light!]);
  }

  /// Graphs fade out towards the edge of the scene instead of ending there.
  int alphaAt(int k) {
    final x = positions[k * 3];
    final y = positions[k * 3 + 1];
    final sides = (Scene.extent - math.sqrt(x * x + y * y)) / 2.5;
    final ends = (request.heightLimit - positions[k * 3 + 2].abs()) / 1.2;
    final share = math.min(sides, ends).clamp(0.0, 1.0);
    return (share * opacities[k] * 255).round();
  }

  final front = Int32List(mesh.vertexCount);
  final back = Int32List(mesh.vertexCount);
  var k = 0;
  for (var n = 0; n < request.equations.length; n++) {
    final own = _Shading.linear(request.equations[n].color);
    for (; k < mesh.vertexEnds[n]; k++) {
      final up = normals[k * 3 + 2];
      final facing =
          normals[k * 3] * sunDirection.x +
          normals[k * 3 + 1] * sunDirection.y +
          up * sunDirection.z;
      final base = request.showsRate ? _Shading.speeds : own;
      final at = request.showsRate ? _Shading.speedIndex(speeds[k]) : 0;
      final sky = light == null ? 1.0 : light.sky[k];
      // Even a point in full shadow keeps some light, so colours stay clear.
      final sun = light == null ? 1.0 : 0.3 + 0.7 * light.sun[k];
      final alpha = alphaAt(k);
      double sunOn(double facing) =>
          math.max(0, 0.35 + 0.65 * facing) * (facing > 0 ? sun : 0.5);
      front[k] = _Shading.lit(base, at, alpha, up, sky, sunOn(facing));
      back[k] = _Shading.lit(base, at, alpha, -up, sky, sunOn(-facing));
    }
  }
  return SceneFrame(
    zoom: request.zoom,
    positions: positions,
    triangles: mesh.triangles,
    lines: mesh.lines,
    curves: mesh.curves,
    front: front,
    back: back,
  );
}

/// Finds a solid shape, with a few layers of it in each part.
Future<List<SolidPart>> _findSolid(
  Equation equation,
  MeshContext context,
  Workers? workers,
  bool Function() isCancelled,
) async {
  final layers = SolidPart.layersOf(context);
  final layersPerPart = workers == null ? layers : 2;
  const blocksWide = 2 * Scene.extent ~/ 1;
  Future<SolidPart?> find(int part, List<int>? seeds, Set<int>? seen) async {
    final job = (
      source: equation.source,
      context: context,
      firstLayer: part * layersPerPart,
      endLayer: (part + 1) * layersPerPart,
      seeds: seeds,
      seen: seen,
    );
    return workers == null
        ? findSolid(job)
        : await workers.run(findSolid, job, isCancelled);
  }

  final count = layers ~/ layersPerPart;
  final seen = [for (var part = 0; part < count; part++) <int>{}];
  final result = <SolidPart>[];
  var wanted = <int, List<int>?>{
    for (var part = 0; part < count; part++) part: null,
  };
  // Follows the shape from part to part until it leads nowhere new.
  while (wanted.isNotEmpty) {
    final found = await Future.wait([
      for (final MapEntry(key: part, value: seeds) in wanted.entries)
        find(part, seeds, seeds == null ? null : seen[part]),
    ]);
    if (isCancelled()) return const [];
    for (final (n, part) in wanted.keys.indexed) {
      seen[part].addAll(found[n]!.seen);
    }
    wanted = {};
    for (final part in found) {
      result.add(part!);
      for (final block in part.outside) {
        final owner = block ~/ (blocksWide * blocksWide) ~/ layersPerPart;
        if (seen[owner].contains(block)) continue;
        final seeds = wanted[owner] ??= [];
        if (!seeds.contains(block)) seeds.add(block);
      }
    }
  }
  return result;
}

/// Shades points. Works from tables, because there are many thousands of points.
abstract final class _Shading {
  static const int _shades = 256;
  static const int _levels = 1024;

  /// Red, green and blue of every speed colour.
  static final Float32List speeds = Float32List.fromList([
    for (var i = 0; i < _shades; i++)
      ...linear(Palette.speedAt(i / (_shades - 1))),
  ]);

  /// Light adds up correctly only on linear values, not on stored ones.
  static Float32List linear(Color color) => Float32List.fromList([
    for (final value in [color.r, color.g, color.b])
      math.pow(value, 1.15).toDouble(),
  ]);

  static final Uint8List _output = Uint8List.fromList([
    for (var i = 0; i <= _levels; i++)
      (math.pow(i / _levels, 0.92) * 255).round(),
  ]);

  /// Where the colour for a speed from 0 to 1 starts in [speeds].
  static int speedIndex(double position) =>
      (position * (_shades - 1)).round() * 3;

  /// The ARGB colour of a point. [up] is how far it faces upwards, and [sky] and
  /// [sun] are how much of each light reaches it.
  ///
  /// The base colour starts at [k] in [base].
  static int lit(
    Float32List base,
    int k,
    int alpha,
    double up,
    double sky,
    double sun,
  ) {
    final mix = up * 0.5 + 0.5;
    final red = base[k] * ((0.54 + 0.16 * mix) * sky + 0.50 * sun);
    final green = base[k + 1] * ((0.55 + 0.18 * mix) * sky + 0.47 * sun);
    final blue = base[k + 2] * ((0.60 + 0.20 * mix) * sky + 0.42 * sun);
    return alpha << 24 | _byte(red) << 16 | _byte(green) << 8 | _byte(blue);
  }

  static int _byte(double value) =>
      _output[value >= 1 ? _levels : (value * _levels).toInt()];
}
