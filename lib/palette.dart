import 'dart:math' as math;

import 'package:flutter/painting.dart';

abstract final class Palette {
  static const Color ground = Color(0xFF20242E);
  static const Color card = Color(0xFF2B3140);
  static const Color cardSelected = Color(0xFF3B4459);
  static const Color active = Color(0xFF414A60);
  static const Color well = Color(0xFF1D212A);
  static const Color ink = Color(0xFFEEF0F5);
  static const Color soft = Color(0xFFA9B1C2);
  static const Color dim = Color(0xFF8C96AB);
  static const Color line = Color(0xFF69748D);
  static const Color grid = Color(0xFF353C4A);
  static const Color axis = Color(0xFF8791A5);
  static const Color error = Color(0xFFFF9D94);

  /// Colours that tell graphs apart.
  static const List<Color> graphs = [
    Color(0xFF5B8DEF),
    Color(0xFFF2B84B),
    Color(0xFF4CC38A),
    Color(0xFFEC6FA9),
    Color(0xFFA48BF5),
    Color(0xFFF0774E),
    Color(0xFF45C5DB),
    Color(0xFFB7CF4C),
  ];

  /// Slow to fast, or flat to steep.
  static const List<Color> speed = [
    Color(0xFF5B8DEF),
    Color(0xFF3FBF9B),
    Color(0xFFF2B84B),
    Color(0xFFEE6055),
  ];

  /// Colour for a [position] from 0 (slowest) to 1 (fastest).
  static Color speedAt(double position) {
    final scaled = position.isNaN
        ? 0.0
        : position.clamp(0.0, 1.0) * (speed.length - 1);
    final index = math.min(scaled.floor(), speed.length - 2);
    return Color.lerp(speed[index], speed[index + 1], scaled - index)!;
  }
}

/// Maps speeds onto 0 to 1.
///
/// The fastest 4% are treated as equal, so one near-vertical spot does not make
/// the rest of the curve look slow. A constant speed maps to 0.
class SpeedScale {
  factory SpeedScale(Iterable<double> speeds) {
    final sorted = speeds.where((speed) => speed.isFinite).toList()..sort();
    if (sorted.isEmpty) return const SpeedScale._(0, double.infinity);
    final low = sorted.first;
    final span = sorted[((sorted.length - 1) * 0.96).floor()] - low;
    return SpeedScale._(
      low,
      span < 1e-3 * (1 + low.abs()) ? double.infinity : span,
    );
  }

  const SpeedScale._(this._low, this._span);

  final double _low;
  final double _span;

  double call(double speed) =>
      speed.isFinite ? ((speed - _low) / _span).clamp(0.0, 1.0) : 1;
}

/// The console font is drawn on a 12 pixel grid, so it is only sharp when each
/// of its pixels covers a whole number of screen pixels.
double sharpFontSize(double wanted, double pixelRatio) {
  final scale = math.max(1, (wanted * pixelRatio / 12).floor());
  return scale * 12 / pixelRatio;
}
