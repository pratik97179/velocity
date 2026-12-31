import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'contours.dart';
import 'equation.dart';
import 'graph_model.dart';
import 'palette.dart';

/// Which part of the 2D graph is visible.
class PlaneView {
  const PlaneView({this.center = Offset.zero, this.zoom = 1});

  /// Far enough to feel endless, while numbers stay accurate.
  static const double minZoom = 1e-6;
  static const double maxZoom = 1e6;

  /// Graph coordinates shown at the middle of the stage.
  final Offset center;

  /// Shared by both axes, so graphs keep their true proportions.
  final double zoom;
}

/// Smallest 1, 2 or 5 times a power of ten that is at least [minimum].
double gridStep(double minimum) {
  final magnitude = math
      .pow(10, (math.log(minimum) / math.ln10).floor())
      .toDouble();
  for (final multiple in const [1, 2, 5]) {
    if (multiple * magnitude >= minimum) return multiple * magnitude;
  }
  return 10 * magnitude;
}

/// The number at grid line [index], ready to paint.
TextPainter gridLabel(int index, double step, double fontSize) {
  // The small offset absorbs rounding error at exact powers of ten.
  final exponent = (math.log(step) / math.ln10 + 1e-9).floor();
  return TextPainter(
    text: TextSpan(
      text: (index * step).toStringAsFixed(math.max(0, -exponent)),
      style: TextStyle(
        fontFamily: 'Console',
        fontSize: fontSize,
        color: Palette.dim,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
}

/// Converts between graph units and canvas pixels. The [stage] is the part of
/// the canvas that no card covers.
class PlaneTransform {
  PlaneTransform(this.size, this.stage, this.view)
    : scale = _fit(stage) * view.zoom;

  static double _fit(Rect stage) =>
      math.max(math.min(stage.width, stage.height * 1.15), 1) / 8.6;

  final Size size;
  final Rect stage;
  final PlaneView view;

  /// Pixels per unit.
  final double scale;

  // Canvas y grows downward, so graph y is flipped.
  Offset toCanvas(Offset point) => Offset(
    stage.center.dx + (point.dx - view.center.dx) * scale,
    stage.center.dy - (point.dy - view.center.dy) * scale,
  );

  Offset toGraph(Offset point) => Offset(
    view.center.dx + (point.dx - stage.center.dx) / scale,
    view.center.dy - (point.dy - stage.center.dy) / scale,
  );

  /// The visible part of the graph. Its top is the smallest y.
  Rect get bounds => Rect.fromPoints(
    toGraph(Offset.zero),
    toGraph(size.bottomRight(Offset.zero)),
  );
}

/// A curve traced by one input that grows at a constant rate.
class PlaneCurve {
  const PlaneCurve(this.pointAt, this.start, this.end);

  /// Returns null for equations that have no drawing order.
  static PlaneCurve? of(
    Equation equation,
    Values values, {
    required Rect bounds,
    required double turns,
  }) {
    final f = equation.evaluate;
    final x = variableIndex('x');
    final y = variableIndex('y');
    final angle = variableIndex(theta);
    return switch (equation.kind) {
      EquationKind.yOfX => PlaneCurve(
        (input) => Offset(input, f(values..[x] = input)),
        bounds.left,
        bounds.right,
      ),
      EquationKind.xOfY => PlaneCurve(
        (input) => Offset(f(values..[y] = input), input),
        bounds.top,
        bounds.bottom,
      ),
      EquationKind.rOfTheta => PlaneCurve(
        (input) => Offset.fromDirection(input, f(values..[angle] = input)),
        0,
        turns * 2 * math.pi,
      ),
      EquationKind.implicit ||
      EquationKind.surface ||
      EquationKind.solid => null,
    };
  }

  final Offset Function(double input) pointAt;
  final double start;
  final double end;

  /// Distance travelled per unit of input.
  double speedAt(double input) {
    // Small compared with the visible part, however far that is zoomed in.
    final step = math.min(1e-4, (end - start) * 1e-5);
    return (pointAt(input + step) - pointAt(input)).distance / step;
  }

  double inputAt(double progress) => start + (end - start) * progress;

  /// True when the curve jumps between two inputs instead of rising steeply.
  ///
  /// Halving the interval shrinks the gap of a continuous curve but not the gap
  /// of a jump.
  bool jumpsBetween(double from, double to) {
    var a = pointAt(from);
    var b = pointAt(to);
    final gap = (b - a).distance;
    for (var i = 0; i < 16; i++) {
      final middle = (from + to) / 2;
      final point = pointAt(middle);
      if (!point.isFinite) return true;
      if ((point - a).distance > (b - point).distance) {
        to = middle;
        b = point;
      } else {
        from = middle;
        a = point;
      }
    }
    return (b - a).distance > gap / 4;
  }
}

/// Draws a curve up to [progress], coloured by speed.
void paintCurve(
  Canvas canvas,
  PlaneCurve curve,
  Offset Function(Offset point) toCanvas, {
  required Rect clip,
  required int samples,
  required double strokeWidth,
  required Color? color,
  double opacity = 1,
  double progress = 1,
  bool showTip = false,
}) {
  final step = (curve.end - curve.start) / samples;
  final speeds = [
    for (var i = 0; i < samples; i++)
      curve.speedAt(curve.start + step * (i + 0.5)),
  ];
  final scale = SpeedScale(speeds);
  Color colorAt(int i) =>
      (color ?? Palette.speedAt(scale(speeds[i]))).withValues(alpha: opacity);

  final paint = Paint()
    ..strokeWidth = strokeWidth
    ..strokeCap = StrokeCap.round;
  final visible = clip.inflate(strokeWidth);
  final end = curve.inputAt(progress);

  var from = curve.start;
  var fromPoint = toCanvas(curve.pointAt(from));
  for (var i = 0; i < samples && from < end; i++) {
    // The last segment ends exactly at the tip, so it moves smoothly.
    final to = math.min(curve.start + step * (i + 1), end);
    final toPoint = toCanvas(curve.pointAt(to));
    final isDrawable =
        fromPoint.isFinite &&
        toPoint.isFinite &&
        (visible.contains(fromPoint) ||
            visible.contains(toPoint) ||
            // Both ends can be off screen while the middle is on it.
            Rect.fromPoints(fromPoint, toPoint).overlaps(visible));
    if (isDrawable &&
        ((toPoint - fromPoint).distance < 24 ||
            !curve.jumpsBetween(from, to))) {
      canvas.drawLine(fromPoint, toPoint, paint..color = colorAt(i));
    }
    from = to;
    fromPoint = toPoint;
  }

  if (showTip && fromPoint.isFinite) {
    final last = (progress * samples).ceil().clamp(1, samples) - 1;
    canvas.drawCircle(fromPoint, 6, Paint()..color = colorAt(last));
  }
}

/// Draws an equation that has no drawing order.
///
/// A relation between x and y is a line. An equation with z is a height map:
/// each line joins points of equal height, from blue (low) to red (high).
void paintLevels(
  Canvas canvas,
  Equation equation,
  Values values,
  Offset Function(Offset pixel) toGraph, {
  required Size size,
  required double cell,
  required double strokeWidth,
  required bool hasColour,
  double opacity = 1,
  int levels = 12,
}) {
  final x = variableIndex('x');
  final y = variableIndex('y');
  final columns = (size.width / cell).ceil();
  final rows = (size.height / cell).ceil();
  ContourGrid sample() => ContourGrid(columns, rows, (column, row) {
    final point = toGraph(Offset(column * cell, row * cell));
    values[x] = point.dx;
    values[y] = point.dy;
    return equation.evaluate(values);
  });

  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth
    ..strokeCap = StrokeCap.round;
  void draw(ContourGrid grid, double level, Color color) {
    final path = Path();
    grid.trace(
      level,
      (from, to) => path
        ..moveTo(from.dx * cell, from.dy * cell)
        ..lineTo(to.dx * cell, to.dy * cell),
    );
    canvas.drawPath(path, paint..color = color.withValues(alpha: opacity));
  }

  Color colorAt(double position) =>
      hasColour ? Palette.speedAt(position) : Palette.ink;

  switch (equation.kind) {
    case EquationKind.surface:
      final grid = sample();
      final range = grid.range;
      if (range == null || range.high - range.low < 1e-9) return;
      final (:low, :high) = range;
      final step = gridStep((high - low) / levels);
      for (var i = (low / step).ceil(); i * step <= high; i++) {
        draw(grid, i * step, colorAt((i * step - low) / (high - low)));
      }
    case EquationKind.solid:
      // Slices through the shape at even heights around z = 0.
      final z = variableIndex('z');
      final height =
          (toGraph(Offset.zero) - toGraph(Offset(0, size.height))).distance;
      final step = gridStep(height / levels / 2);
      final reach = levels ~/ 2;
      for (var i = -reach; i <= reach; i++) {
        values[z] = i * step;
        draw(sample(), 0, colorAt((i + reach) / (2 * reach)));
      }
    default:
      draw(sample(), 0, Palette.ink);
  }
}

/// Draws the 2D grid, axes, unit markers and every visible equation.
class PlanePainter extends CustomPainter {
  PlanePainter({
    required this.model,
    required this.progress,
    required this.view,
    required this.stage,
    required this.labelSize,
  }) : super(repaint: Listenable.merge([model, progress, view]));

  final GraphModel model;
  final Animation<double> progress;
  final ValueNotifier<PlaneView> view;
  final Rect stage;
  final double labelSize;

  static const double _minCell = 28;
  static const double _labelGap = 5;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final transform = PlaneTransform(size, stage, view.value);
    _paintGrid(canvas, transform);

    final isRunning = progress.value < 1;
    for (final item in model.items) {
      final equation = item.equation;
      if (!item.isVisible || equation == null) continue;
      final opacity = item == model.selected ? 1.0 : 0.5;
      final curve = PlaneCurve.of(
        equation,
        model.values,
        bounds: transform.bounds,
        turns: model.turns,
      );
      if (curve == null) {
        paintLevels(
          canvas,
          equation,
          model.values,
          transform.toGraph,
          size: size,
          cell: equation.kind == EquationKind.solid ? 8 : 6,
          strokeWidth: equation.kind.usesHeight ? 1.8 : 2.5,
          hasColour: model.options.contains(GraphOption.colour),
          // There is no drawing order to follow, so it fades in.
          opacity: opacity * progress.value,
        );
        continue;
      }
      paintCurve(
        canvas,
        curve,
        transform.toCanvas,
        clip: Offset.zero & size,
        samples: 600,
        strokeWidth: 3,
        color: model.options.contains(GraphOption.colour) ? null : Palette.ink,
        opacity: opacity,
        progress: progress.value,
        showTip: isRunning,
      );
    }
  }

  void _paintGrid(Canvas canvas, PlaneTransform transform) {
    final size = transform.size;
    final bounds = transform.bounds;
    final origin = transform.toCanvas(Offset.zero);
    final step = gridStep(_minCell / transform.scale);

    // Grid lines are numbered from the origin: line i is at i times the step.
    final columns = [
      for (var i = (bounds.left / step).ceil(); i * step <= bounds.right; i++)
        (i, transform.toCanvas(Offset(i * step, 0)).dx),
    ];
    final rows = [
      for (var i = (bounds.top / step).ceil(); i * step <= bounds.bottom; i++)
        (i, transform.toCanvas(Offset(0, i * step)).dy),
    ];

    if (model.options.contains(GraphOption.grid)) {
      final paint = Paint()
        ..color = Palette.grid
        ..strokeWidth = 1;
      for (final (_, x) in columns) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      }
      for (final (_, y) in rows) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
    }

    final axisPaint = Paint()
      ..color = Palette.axis
      ..strokeWidth = 1.4;
    canvas
      ..drawLine(Offset(0, origin.dy), Offset(size.width, origin.dy), axisPaint)
      ..drawLine(
        Offset(origin.dx, 0),
        Offset(origin.dx, size.height),
        axisPaint,
      );

    if (!model.options.contains(GraphOption.numbers)) return;
    // Numbers stay on the stage when their axis is off screen.
    // Long numbers skip lines, so they never run into each other.
    var widest = 0.0;
    for (final (i, _) in [?columns.firstOrNull, ?columns.lastOrNull]) {
      final label = gridLabel(i, step, labelSize);
      widest = math.max(widest, label.width);
      label.dispose();
    }
    final every = ((widest + 2 * _labelGap) / (step * transform.scale)).ceil();
    for (final (i, x) in columns) {
      if (i == 0 || i % every != 0) continue;
      final label = gridLabel(i, step, labelSize);
      final y = math.max(
        stage.top,
        math.min(origin.dy + _labelGap, stage.bottom - label.height),
      );
      label
        ..paint(canvas, Offset(x - label.width / 2, y))
        ..dispose();
    }
    for (final (i, y) in rows) {
      if (i == 0) continue;
      final label = gridLabel(i, step, labelSize);
      final x = (origin.dx - label.width - _labelGap).clamp(
        _labelGap,
        size.width - label.width - _labelGap,
      );
      label.paint(canvas, Offset(x, y - label.height / 2));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(PlanePainter oldDelegate) =>
      oldDelegate.model != model ||
      oldDelegate.progress != progress ||
      oldDelegate.view != view ||
      oldDelegate.stage != stage ||
      oldDelegate.labelSize != labelSize;
}
