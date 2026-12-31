import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'equation.dart';
import 'graph_model.dart';

/// A point on a graph that sets a letter when dragged.
class GraphHandle {
  const GraphHandle(this.letter, this.locate);

  final String letter;

  /// Where the handle is on the canvas for the given variable values, or null
  /// when that point has no place on screen.
  final Offset? Function(Values values) locate;

  static const double _spacing = 70;

  /// Picks one point per letter, where changing that letter moves the graph
  /// most. [candidates] are possible points on the selected graph.
  static List<GraphHandle> pick(
    GraphModel model,
    List<Offset? Function(Values values)> candidates,
    Rect stage,
  ) {
    final area = stage.deflate(24);
    final handles = <GraphHandle>[];
    final taken = <Offset>[];
    for (final letter in model.selected?.equation?.parameters ?? <String>[]) {
      final parameter = model.parameters[letter]!;
      final index = variableIndex(letter);
      final nudge = (parameter.max - parameter.min) * 0.004;
      var bestScore = double.negativeInfinity;
      GraphHandle? best;
      Offset? bestPoint;
      for (final locate in candidates) {
        final values = model.values;
        final point = locate(values);
        if (point == null || !area.contains(point)) continue;
        final moved = locate(values..[index] += nudge);
        if (moved == null) continue;
        var score = math.min((moved - point).distance, 14.0);
        if (!(score > 0.05)) continue;
        if (taken.any((other) => (other - point).distance < _spacing)) {
          score *= 0.1;
        }
        // Prefer the middle of the screen when points are equally good.
        score -= (point - stage.center).distance / stage.longestSide * 2;
        if (score > bestScore) {
          bestScore = score;
          best = GraphHandle(letter, locate);
          bestPoint = point;
        }
      }
      if (best != null) {
        handles.add(best);
        taken.add(bestPoint!);
      }
    }
    return handles;
  }

  /// The value that brings the handle closest to [target].
  double solve(GraphModel model, Offset target) {
    final parameter = model.parameters[letter]!;
    final span = parameter.max - parameter.min;
    final values = model.values;
    final index = variableIndex(letter);
    final current = parameter.value;
    // Searching near the current value stops periodic graphs from jumping.
    var low = math.max(parameter.min, current - span * 0.3);
    var high = math.min(parameter.max, current + span * 0.3);
    var best = current;
    var bestError = double.infinity;
    for (var pass = 0; pass < 3; pass++) {
      const steps = 80;
      final step = (high - low) / steps;
      for (var i = 0; i <= steps; i++) {
        final value = low + step * i;
        final point = locate(values..[index] = value);
        if (point == null) continue;
        final error =
            (point - target).distance + (value - current).abs() / span * 10;
        if (error < bestError) {
          bestError = error;
          best = value;
        }
      }
      low = math.max(parameter.min, best - step);
      high = math.min(parameter.max, best + step);
    }
    return best;
  }
}
