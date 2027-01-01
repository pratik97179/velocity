import 'dart:developer';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'contours.dart';
import 'equation.dart';
import 'graph_model.dart';
import 'palette.dart';

/// Which part of the 2D graph is visible.
class PlaneView {
  const PlaneView({this.center = Offset.zero, this.zoom = 1, this.angle = 0});

  /// Far enough to feel endless, while numbers stay accurate.
  static const double minZoom = 1e-6;
  static const double maxZoom = 1e6;

  /// Graph coordinates shown at the middle of the stage.
  final Offset center;

  /// Shared by both axes, so graphs keep their true proportions.
  final double zoom;

  /// How far the graph is turned, clockwise in radians.
  final double angle;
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
  return axisText(
    (index * step).toStringAsFixed(math.max(0, -exponent)),
    fontSize,
    Palette.dim,
  );
}

final Map<(String, double, Color), TextPainter> _texts = {};

/// Text that is laid out once and then reused, because the same few numbers are
/// drawn on every frame. Shared, so do not dispose it.
TextPainter axisText(String text, double fontSize, Color color) {
  if (_texts.length > 500) _texts.clear();
  return _texts.putIfAbsent(
    (text, fontSize, color),
    () => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Console',
          fontSize: fontSize,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(),
  );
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

  late final double _cos = math.cos(view.angle);
  late final double _sin = math.sin(view.angle);

  // Canvas y grows downward, so graph y is flipped.
  Offset toCanvas(Offset point) {
    final x = (point.dx - view.center.dx) * scale;
    final y = -(point.dy - view.center.dy) * scale;
    return stage.center + Offset(x * _cos - y * _sin, x * _sin + y * _cos);
  }

  Offset toGraph(Offset point) {
    final turned = point - stage.center;
    final x = turned.dx * _cos + turned.dy * _sin;
    final y = turned.dy * _cos - turned.dx * _sin;
    return view.center + Offset(x / scale, -y / scale);
  }

  /// The smallest upright part of the graph that covers the canvas. Its top is
  /// the smallest y.
  Rect get bounds {
    final canvas = Offset.zero & size;
    final corners = [
      canvas.topLeft,
      canvas.topRight,
      canvas.bottomLeft,
      canvas.bottomRight,
    ].map(toGraph);
    final xs = corners.map((corner) => corner.dx);
    final ys = corners.map((corner) => corner.dy);
    return Rect.fromLTRB(
      xs.reduce(math.min),
      ys.reduce(math.min),
      xs.reduce(math.max),
      ys.reduce(math.max),
    );
  }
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
  required bool showsRate,
  required Color color,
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
      showsRate ? Palette.speedAt(position) : color;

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
      draw(sample(), 0, color);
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
      final opacity = item == model.selected ? 1.0 : 0.65;
      final curve = PlaneCurve.of(
        equation,
        model.values,
        bounds: transform.bounds,
        turns: model.turns,
      );
      if (curve == null) {
        Timeline.startSync('2D contours');
        paintLevels(
          canvas,
          equation,
          model.values,
          transform.toGraph,
          size: size,
          cell: equation.kind == EquationKind.solid ? 8 : 6,
          strokeWidth: equation.kind.usesHeight ? 1.8 : 2.5,
          showsRate: model.options.contains(GraphOption.rate),
          color: item.color,
          // There is no drawing order to follow, so it fades in.
          opacity: opacity * progress.value,
        );
        Timeline.finishSync();
        continue;
      }
      paintCurve(
        canvas,
        curve,
        transform.toCanvas,
        clip: Offset.zero & size,
        samples: 600,
        strokeWidth: 3,
        color: model.options.contains(GraphOption.rate) ? null : item.color,
        opacity: opacity,
        progress: progress.value,
        showTip: isRunning,
      );
    }
  }

  void _paintGrid(Canvas canvas, PlaneTransform transform) {
    final bounds = transform.bounds;
    final step = gridStep(_minCell / transform.scale);
    Offset at(double x, double y) => transform.toCanvas(Offset(x, y));

    // Grid lines are numbered from the origin: line i is at i times the step.
    Iterable<int> linesIn(double from, double to) sync* {
      for (var i = (from / step).ceil(); i * step <= to; i++) {
        yield i;
      }
    }

    void drawColumn(double x, Paint paint) =>
        canvas.drawLine(at(x, bounds.top), at(x, bounds.bottom), paint);
    void drawRow(double y, Paint paint) =>
        canvas.drawLine(at(bounds.left, y), at(bounds.right, y), paint);

    if (model.options.contains(GraphOption.grid)) {
      final paint = Paint()
        ..color = Palette.grid
        ..strokeWidth = 1;
      for (final i in linesIn(bounds.left, bounds.right)) {
        drawColumn(i * step, paint);
      }
      for (final i in linesIn(bounds.top, bounds.bottom)) {
        drawRow(i * step, paint);
      }
    }

    final axisPaint = Paint()
      ..color = Palette.axis
      ..strokeWidth = 1.4;
    drawColumn(0, axisPaint);
    drawRow(0, axisPaint);

    if (!model.options.contains(GraphOption.numbers)) return;
    final screen = Offset.zero & transform.size;
    final alongX = at(1, 0) - at(0, 0);
    _paintNumbers(
      canvas,
      linesIn(bounds.left, bounds.right).toList(),
      step,
      screen: screen,
      spacing: alongX / alongX.distance * step * transform.scale,
      lineAt: (x) => (at(x, bounds.top), at(x, bounds.bottom), at(x, 0)),
    );
    final alongY = at(0, 1) - at(0, 0);
    _paintNumbers(
      canvas,
      linesIn(bounds.top, bounds.bottom).toList(),
      step,
      screen: screen,
      spacing: alongY / alongY.distance * step * transform.scale,
      lineAt: (y) => (at(bounds.left, y), at(bounds.right, y), at(0, y)),
    );
  }

  /// Writes a number where each grid line meets the other axis, all the way
  /// across the [screen]. An axis that is out of view has its numbers at the
  /// edge of the [stage]. Numbers stay upright when the graph is turned.
  void _paintNumbers(
    Canvas canvas,
    List<int> lines,
    double step, {
    required Rect screen,
    required Offset spacing,
    required (Offset, Offset, Offset) Function(double at) lineAt,
  }) {
    if (lines.isEmpty) return;
    // Long numbers skip lines, so they never run into each other.
    var widest = 0.0;
    var height = 0.0;
    for (final i in {lines.first, lines.last}) {
      final label = gridLabel(i, step, labelSize);
      widest = math.max(widest, label.width);
      height = label.height;
    }
    final every = math.max(
      1,
      math
          .min(
            (widest + 2 * _labelGap) / spacing.dx.abs(),
            (height + _labelGap) / spacing.dy.abs(),
          )
          .ceil(),
    );
    final isAcross = spacing.dx.abs() >= spacing.dy.abs();
    // Leaves room for the numbers themselves.
    final inner = Rect.fromLTRB(
      stage.left + (isAcross ? 0 : widest + 2 * _labelGap),
      stage.top,
      stage.right - _labelGap,
      stage.bottom - (isAcross ? height + _labelGap : 0),
    );
    final area = isAcross
        ? Rect.fromLTRB(screen.left, inner.top, screen.right, inner.bottom)
        : Rect.fromLTRB(inner.left, screen.top, inner.right, screen.bottom);
    final axisStart = lineAt(lines.first * step).$3;
    final axisEnd = lineAt(lines.last * step).$3;
    final showsAxis =
        _nearestInside(axisStart, axisEnd, axisStart, inner) != null;
    for (final i in lines) {
      if (i == 0 || i % every != 0) continue;
      final (from, to, onAxis) = lineAt(i * step);
      final place = showsAxis ? onAxis : _nearestInside(from, to, onAxis, area);
      if (place == null || !screen.contains(place)) continue;
      final label = gridLabel(i, step, labelSize);
      label.paint(
        canvas,
        place +
            (isAcross
                ? Offset(-label.width / 2, _labelGap)
                : Offset(-label.width - _labelGap, -label.height / 2)),
      );
    }
  }

  /// The point of a line inside [area] that is nearest to [wanted], which lies
  /// on that line.
  static Offset? _nearestInside(
    Offset from,
    Offset to,
    Offset wanted,
    Rect area,
  ) {
    final along = to - from;
    var (start, end) = (0.0, 1.0);
    for (final (at, by, low, high) in [
      (from.dx, along.dx, area.left, area.right),
      (from.dy, along.dy, area.top, area.bottom),
    ]) {
      if (by.abs() < 1e-9) {
        if (at < low || at > high) return null;
        continue;
      }
      start = math.max(start, math.min((low - at) / by, (high - at) / by));
      end = math.min(end, math.max((low - at) / by, (high - at) / by));
    }
    if (start > end) return null;
    final offset = wanted - from;
    final share =
        (offset.dx * along.dx + offset.dy * along.dy) / along.distanceSquared;
    return from + along * share.clamp(start, end);
  }

  @override
  bool shouldRepaint(PlanePainter oldDelegate) =>
      oldDelegate.model != model ||
      oldDelegate.progress != progress ||
      oldDelegate.view != view ||
      oldDelegate.stage != stage ||
      oldDelegate.labelSize != labelSize;
}
