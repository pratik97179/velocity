import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Which part of the graph is visible.
class GraphView {
  const GraphView({required this.center, this.zoomX = 1, this.zoomY = 1});

  /// Graph coordinates shown at the middle of the canvas.
  final Offset center;

  /// Zoom of each axis. At 1, the full wave fits the canvas width and both
  /// axes have the same scale, so the wave has its true proportions.
  final double zoomX;
  final double zoomY;
}

/// Converts between graph units and canvas pixels.
class GraphTransform {
  GraphTransform(this.size, this.view, double xMax)
    : scaleX = _fitScale(size, xMax) * view.zoomX,
      scaleY = _fitScale(size, xMax) * view.zoomY;

  static const double _padding = 24;

  final Size size;
  final GraphView view;

  /// Pixels per unit along each axis.
  final double scaleX;
  final double scaleY;

  static double _fitScale(Size size, double xMax) =>
      math.max(size.width - 2 * _padding, 1) / xMax;

  // Canvas y grows downward, so graph y is flipped.
  Offset toCanvas(double x, double y) => Offset(
    size.width / 2 + (x - view.center.dx) * scaleX,
    size.height / 2 - (y - view.center.dy) * scaleY,
  );

  Offset toGraph(Offset point) => Offset(
    view.center.dx + (point.dx - size.width / 2) / scaleX,
    view.center.dy - (point.dy - size.height / 2) / scaleY,
  );
}

/// A curve traced by one input that grows at a constant rate.
class _Curve {
  const _Curve({
    required this.point,
    required this.speed,
    this.period = double.infinity,
  });

  /// Position in graph units.
  final Offset Function(double input) point;

  /// Distance travelled per unit of input.
  final double Function(double input) speed;

  /// Input after which the curve retraces itself.
  final double period;
}

/// y = cos(x)
final _cartesian = _Curve(
  point: (x) => Offset(x, math.cos(x)),
  speed: (x) => math.sqrt(1 + math.pow(math.sin(x), 2)),
);

/// r = cos(angle), a circle that is complete after half a turn.
final _polar = _Curve(
  point: (angle) => Offset.fromDirection(angle, math.cos(angle)),
  // sqrt(r'^2 + r^2) = sqrt(sin^2 + cos^2), so the speed is constant.
  speed: (_) => 1,
  period: math.pi,
);

/// Draws y = cos(x) and r = cos(x) from x = 0 up to `progress * xMax`,
/// coloured by drawing speed.
class CosinePainter extends CustomPainter {
  CosinePainter({
    required this.progress,
    required this.view,
    required this.xMax,
  }) : super(repaint: Listenable.merge([progress, view]));

  final Animation<double> progress;
  final ValueNotifier<GraphView> view;
  final double xMax;

  static const double _pixelsPerSample = 2;
  static const double _strokeWidth = 3;
  static const double _tipRadius = 5;

  /// Slowest and fastest speeds reached by the two curves.
  static const double _minSpeed = 1;
  static const double _maxSpeed = math.sqrt2;

  /// Slow to fast: blue, green, yellow, red.
  static const List<Color> _speedColors = [
    Color(0xFF1565C0),
    Color(0xFF2E9D46),
    Color(0xFFF9A825),
    Color(0xFFD32F2F),
  ];

  static Color _speedColor(double speed) {
    final position =
        ((speed - _minSpeed) / (_maxSpeed - _minSpeed)).clamp(0.0, 1.0) *
        (_speedColors.length - 1);
    final index = math.min(position.floor(), _speedColors.length - 2);
    return Color.lerp(
      _speedColors[index],
      _speedColors[index + 1],
      position - index,
    )!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final transform = GraphTransform(size, view.value, xMax);
    _paintCurve(canvas, transform, _cartesian);
    _paintCurve(canvas, transform, _polar);
  }

  void _paintCurve(Canvas canvas, GraphTransform transform, _Curve curve) {
    final current = progress.value * xMax;
    // Repeat laps cover the same line, so only the first needs drawing.
    final end = math.min(current, curve.period);
    final step =
        _pixelsPerSample / math.max(transform.scaleX, transform.scaleY);
    final visible = (Offset.zero & transform.size).inflate(_strokeWidth);

    Offset canvasPoint(double input) {
      final point = curve.point(input);
      return transform.toCanvas(point.dx, point.dy);
    }

    final paint = Paint()
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round;
    var from = canvasPoint(0);
    for (var input = 0.0; input < end; input += step) {
      // The last segment ends exactly at the tip, so it moves smoothly.
      final next = math.min(input + step, end);
      final to = canvasPoint(next);
      if (visible.contains(from) || visible.contains(to)) {
        paint.color = _speedColor(curve.speed((input + next) / 2));
        canvas.drawLine(from, to, paint);
      }
      from = to;
    }

    // The dot keeps moving while the polar curve retraces itself.
    canvas.drawCircle(
      canvasPoint(current),
      _tipRadius,
      Paint()..color = _speedColor(curve.speed(current)),
    );
  }

  @override
  bool shouldRepaint(CosinePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.view != view ||
      oldDelegate.xMax != xMax;
}

/// Draws the background: a grid, the axes and their unit markers.
class GridPainter extends CustomPainter {
  GridPainter({
    required this.view,
    required this.xMax,
    required this.axisColor,
    required this.gridColor,
    required this.labelColor,
    required this.safeArea,
  }) : super(repaint: view);

  final ValueNotifier<GraphView> view;
  final double xMax;
  final Color axisColor;
  final Color gridColor;
  final Color labelColor;

  /// Keeps markers clear of the system bars.
  final EdgeInsets safeArea;

  static const double _minCellPixels = 20;
  static const double _labelGap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final transform = GraphTransform(size, view.value, xMax);
    final stepX = _gridStep(transform.scaleX);
    final stepY = _gridStep(transform.scaleY);
    final origin = transform.toCanvas(0, 0);

    // Grid lines are numbered from the origin: line i is at i times the step.
    final topLeft = transform.toGraph(Offset.zero);
    final bottomRight = transform.toGraph(size.bottomRight(Offset.zero));
    final firstX = (topLeft.dx / stepX).ceil();
    final lastX = (bottomRight.dx / stepX).floor();
    final firstY = (bottomRight.dy / stepY).ceil();
    final lastY = (topLeft.dy / stepY).floor();

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = firstX; i <= lastX; i++) {
      final x = transform.toCanvas(i * stepX, 0).dx;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var i = firstY; i <= lastY; i++) {
      final y = transform.toCanvas(0, i * stepY).dy;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final axisPaint = Paint()
      ..color = axisColor
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(0, origin.dy),
      Offset(size.width, origin.dy),
      axisPaint,
    );
    canvas.drawLine(
      Offset(origin.dx, 0),
      Offset(origin.dx, size.height),
      axisPaint,
    );

    // Skip some x markers when they are too wide for one cell.
    final widest = math.max(
      _labelWidth(firstX, stepX),
      _labelWidth(lastX, stepX),
    );
    final every = ((widest + 2 * _labelGap) / (stepX * transform.scaleX))
        .ceil();
    for (var i = firstX; i <= lastX; i++) {
      if (i % every != 0) continue;
      final label = _label(i, stepX);
      final x = transform.toCanvas(i * stepX, 0).dx;
      _paintLabel(
        canvas,
        size,
        label,
        Offset(
          // Zero sits left of the y-axis instead of on top of it.
          i == 0 ? x - label.width - _labelGap : x - label.width / 2,
          origin.dy + _labelGap,
        ),
        stickToY: true,
      );
    }
    for (var i = firstY; i <= lastY; i++) {
      if (i == 0) continue;
      final label = _label(i, stepY);
      final y = transform.toCanvas(0, i * stepY).dy;
      _paintLabel(
        canvas,
        size,
        label,
        Offset(origin.dx - label.width - _labelGap, y - label.height / 2),
        stickToX: true,
      );
    }
  }

  /// Smallest 1, 2 or 5 times a power of ten that keeps cells readable.
  static double _gridStep(double scale) {
    final minStep = _minCellPixels / scale;
    final magnitude = math
        .pow(10, (math.log(minStep) / math.ln10).floor())
        .toDouble();
    for (final multiple in const [1, 2, 5]) {
      if (multiple * magnitude >= minStep) return multiple * magnitude;
    }
    return 10 * magnitude;
  }

  TextPainter _label(int index, double step) {
    // The small offset absorbs rounding error at exact powers of ten.
    final exponent = (math.log(step) / math.ln10 + 1e-9).floor();
    return TextPainter(
      text: TextSpan(
        text: (index * step).toStringAsFixed(math.max(0, -exponent)),
        style: TextStyle(color: labelColor, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  double _labelWidth(int index, double step) {
    final label = _label(index, step);
    final width = label.width;
    label.dispose();
    return width;
  }

  /// Markers stick to the screen edge when their axis is off screen.
  void _paintLabel(
    Canvas canvas,
    Size size,
    TextPainter label,
    Offset position, {
    bool stickToX = false,
    bool stickToY = false,
  }) {
    var Offset(:dx, :dy) = position;
    if (stickToX) {
      final min = safeArea.left + _labelGap;
      final max = size.width - safeArea.right - label.width - _labelGap;
      dx = math.max(min, math.min(dx, max));
    }
    if (stickToY) {
      final min = safeArea.top + _labelGap;
      final max = size.height - safeArea.bottom - label.height - _labelGap;
      dy = math.max(min, math.min(dy, max));
    }
    label.paint(canvas, Offset(dx, dy));
    label.dispose();
  }

  @override
  bool shouldRepaint(GridPainter oldDelegate) =>
      oldDelegate.view != view ||
      oldDelegate.xMax != xMax ||
      oldDelegate.axisColor != axisColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.safeArea != safeArea;
}
