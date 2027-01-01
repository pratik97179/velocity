import 'dart:math' as math;
import 'dart:typed_data';

import 'dart:ui';

/// A grid of sampled values that contour lines can be traced through.
///
/// Positions are in grid units: column first, then row.
class ContourGrid {
  ContourGrid(this.columns, this.rows, this._valueAt)
    : _corners = Float64List((columns + 1) * (rows + 1)) {
    for (var row = 0; row <= rows; row++) {
      for (var column = 0; column <= columns; column++) {
        _corners[row * (columns + 1) + column] = _valueAt(
          column.toDouble(),
          row.toDouble(),
        );
      }
    }
  }

  final int columns;
  final int rows;
  final double Function(double column, double row) _valueAt;
  final Float64List _corners;

  /// The range of values, ignoring the most extreme 3% at each end.
  ({double low, double high})? get range {
    final sorted = [
      for (var i = 0; i < _corners.length; i += 5)
        if (_corners[i].isFinite) _corners[i],
    ]..sort();
    if (sorted.isEmpty) return null;
    double at(double share) => sorted[((sorted.length - 1) * share).round()];
    return (low: at(0.03), high: at(0.97));
  }

  /// Traces where the value equals [level], using marching squares.
  ///
  /// Higher values lie on the left of every segment, seen with rows going up.
  void trace(double level, void Function(Offset from, Offset to) addSegment) {
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final i = row * (columns + 1) + column;
        final a = _corners[i] - level;
        final b = _corners[i + 1] - level;
        final c = _corners[i + columns + 1] - level;
        final d = _corners[i + columns + 2] - level;
        final isHigh = a > 0;
        if (isHigh == b > 0 && isHigh == c > 0 && isHigh == d > 0) continue;

        final x = column.toDouble();
        final y = row.toDouble();
        final points = [
          ?_crossing(x, y, x + 1, y, a, b, level),
          ?_crossing(x + 1, y, x + 1, y + 1, b, d, level),
          ?_crossing(x, y + 1, x + 1, y + 1, c, d, level),
          ?_crossing(x, y, x, y + 1, a, c, level),
        ];
        final riseX = b + d - a - c;
        final riseY = c + d - a - b;
        for (var p = 0; p + 1 < points.length; p += 2) {
          final along = points[p + 1] - points[p];
          final isLeftHigher = -along.dy * riseX + along.dx * riseY >= 0;
          addSegment(
            points[isLeftHigher ? p : p + 1],
            points[isLeftHigher ? p + 1 : p],
          );
        }
      }
    }
  }

  Offset? _crossing(
    double fromX,
    double fromY,
    double toX,
    double toY,
    double from,
    double to,
    double level,
  ) {
    if (!from.isFinite || !to.isFinite || (from > 0) == (to > 0)) return null;
    final share = findCrossing(
      from,
      to,
      (share) =>
          _valueAt(
            fromX + (toX - fromX) * share,
            fromY + (toY - fromY) * share,
          ) -
          level,
    );
    return share == null
        ? null
        : Offset(fromX + (toX - fromX) * share, fromY + (toY - fromY) * share);
  }
}

/// Finds where a value that is [from] at 0 and [to] at 1 crosses zero, as a
/// share of the way.
///
/// Returns null where the sign flips without passing zero, as at the breaks of
/// tan(x) and 1/x.
double? findCrossing(
  double from,
  double to,
  double Function(double share) valueAt,
) {
  // On the way to a break the value only grows, so it stays above this.
  final limit = math.min(from.abs(), to.abs()) * 0.9;
  var share = from / (from - to);
  var value = valueAt(share);
  if (value.abs() <= limit) return share;
  var (low, high) = (0.0, 1.0);
  for (var step = 0; step < 10 && value.isFinite; step++) {
    if ((value > 0) == (from > 0)) {
      low = share;
    } else {
      high = share;
    }
    share = (low + high) / 2;
    value = valueAt(share);
    if (value.abs() <= limit) return share;
  }
  return null;
}
