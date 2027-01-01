import 'package:flutter/material.dart';

import 'equation.dart';
import 'graph_model.dart';
import 'palette.dart';
import 'plane_painter.dart';

/// A small live drawing of one equation.
class EquationThumbnail extends StatelessWidget {
  const EquationThumbnail({super.key, required this.model, required this.item});

  static const double size = 40;

  final GraphModel model;
  final PlotItem item;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: ColoredBox(
        // A faint version of the graph's own colour.
        color: Color.alphaBlend(
          item.color.withValues(alpha: 0.2),
          Palette.well,
        ),
        child: CustomPaint(
          size: const Size.square(size),
          painter: _ThumbnailPainter(
            equation: item.equation,
            values: model.values,
            turns: model.turns,
            color: item.color,
          ),
        ),
      ),
    );
  }
}

class _ThumbnailPainter extends CustomPainter {
  const _ThumbnailPainter({
    required this.equation,
    required this.values,
    required this.turns,
    required this.color,
  });

  final Equation? equation;
  final Values values;
  final double turns;
  final Color color;

  /// Units shown from the middle to each edge.
  static const double _extent = 4.5;

  @override
  void paint(Canvas canvas, Size size) {
    final equation = this.equation;
    if (equation == null) return;
    final center = size.center(Offset.zero);
    final scale = size.width / 2 / _extent;
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.2;

    if (equation.kind == EquationKind.surface) {
      _paintSurface(canvas, equation, center, line);
      return;
    }
    final curve = PlaneCurve.of(
      equation,
      values,
      bounds: Rect.fromCircle(center: Offset.zero, radius: _extent),
      turns: turns,
    );
    if (curve == null) {
      paintLevels(
        canvas,
        equation,
        values,
        (pixel) => Offset(
          (pixel.dx - center.dx) / scale,
          (center.dy - pixel.dy) / scale,
        ),
        size: size,
        cell: 2,
        strokeWidth: equation.kind == EquationKind.solid ? 1.2 : 1.8,
        showsRate: false,
        color: color,
        levels: 6,
      );
      return;
    }
    paintCurve(
      canvas,
      curve,
      (point) =>
          Offset(center.dx + point.dx * scale, center.dy - point.dy * scale),
      clip: Offset.zero & size,
      samples: 120,
      strokeWidth: 1.8,
      color: color,
    );
  }

  void _paintSurface(
    Canvas canvas,
    Equation equation,
    Offset center,
    Paint paint,
  ) {
    final x = variableIndex('x');
    final y = variableIndex('y');
    for (final alongX in const [true, false]) {
      for (var line = 0; line < 4; line++) {
        final fixed = -4 + line * 8 / 3;
        Offset? previous;
        for (var moving = -4.0; moving <= 4; moving += 0.4) {
          values[x] = alongX ? moving : fixed;
          values[y] = alongX ? fixed : moving;
          final z = equation.evaluate(values);
          final point = z.isFinite
              ? center +
                    Offset(
                      (values[x] - values[y]) * 2.4,
                      (values[x] + values[y]) * 1.2 - z.clamp(-4, 4) * 2.6,
                    )
              : null;
          if (previous != null && point != null) {
            canvas.drawLine(previous, point, paint);
          }
          previous = point;
        }
      }
    }
  }

  /// Repaints only for a change that shows, because the graph around it changes
  /// far more often.
  @override
  bool shouldRepaint(_ThumbnailPainter oldDelegate) =>
      oldDelegate.equation != equation ||
      oldDelegate.turns != turns ||
      oldDelegate.color != color ||
      (equation?.parameters ?? const []).any((letter) {
        final index = variableIndex(letter);
        return oldDelegate.values[index] != values[index];
      });
}
