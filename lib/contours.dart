import 'dart:math' as math;
import 'dart:typed_data';

import 'dart:ui';

/// A grid of sampled values that contour lines can be traced through.
///
/// Positions are in grid units: column first, then row.
class ContourGrid {
  ContourGrid(this.columns, this.rows, this._valueAt)
    : _isBreak = null,
      _onBreak = null,
      _corners = Float64List((columns + 1) * (rows + 1)) {
    for (var row = 0; row <= rows; row++) {
      for (var column = 0; column <= columns; column++) {
        _corners[row * (columns + 1) + column] = _valueAt(
          column.toDouble(),
          row.toDouble(),
        );
      }
    }
  }

  ContourGrid._slice(
    this.columns,
    this.rows,
    this._corners,
    this._valueAt,
    this._isBreak,
    this._onBreak,
  );

  final int columns;
  final int rows;
  final double Function(double column, double row) _valueAt;
  final Float64List _corners;

  /// Whether an edge is already known to break between two values.
  final bool Function(_Edge edge, double from, double to)? _isBreak;
  final void Function(_Edge edge, double low, double high)? _onBreak;

  /// Traces where the value equals [level], using marching squares.
  ///
  /// Higher values lie on the left of every segment, seen with rows going up.
  /// Cells on the line are first divided into [split] by [split] smaller ones.
  void trace(
    double level,
    void Function(Offset from, Offset to) addSegment, {
    int split = 1,
  }) {
    if (split == 1) {
      _march(Offset.zero, 1, columns, rows, _corners, level, addSegment);
      return;
    }
    final isQueued = List.filled(columns * rows, false);
    final queue = <(int, int)>[];
    void add(int column, int row) {
      if (column < 0 || row < 0 || column >= columns || row >= rows) return;
      if (isQueued[row * columns + column]) return;
      isQueued[row * columns + column] = true;
      queue.add((column, row));
    }

    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final i = row * (columns + 1) + column;
        final isHigh = _corners[i] > level;
        if (isHigh != _corners[i + 1] > level ||
            isHigh != _corners[i + columns + 1] > level ||
            isHigh != _corners[i + columns + 2] > level) {
          add(column, row);
        }
      }
    }

    final side = split + 1;
    final inner = Float64List(side * side);
    // The queue grows when a line turns out to enter a neighbouring cell.
    for (var q = 0; q < queue.length; q++) {
      final (column, row) = queue[q];
      for (var y = 0; y <= split; y++) {
        for (var x = 0; x <= split; x++) {
          inner[y * side + x] = x % split == 0 && y % split == 0
              ? _corners[(row + y ~/ split) * (columns + 1) +
                    column +
                    x ~/ split]
              : _valueAt(column + x / split, row + y / split);
        }
      }
      _march(
        Offset(column.toDouble(), row.toDouble()),
        1 / split,
        split,
        split,
        inner,
        level,
        addSegment,
      );
      bool crosses(int start, int step) {
        for (var i = 0; i < split; i++) {
          final from = inner[start + i * step];
          final to = inner[start + (i + 1) * step];
          if (from > level != to > level) return true;
        }
        return false;
      }

      if (crosses(0, 1)) add(column, row - 1);
      if (crosses(split * side, 1)) add(column, row + 1);
      if (crosses(0, side)) add(column - 1, row);
      if (crosses(split, side)) add(column + 1, row);
    }
  }

  /// Traces through cells of [size] that start at [origin].
  void _march(
    Offset origin,
    double size,
    int columns,
    int rows,
    Float64List corners,
    double level,
    void Function(Offset from, Offset to) addSegment,
  ) {
    // Neighbouring cells share an edge, so each crossing is found only once.
    final below = List<Offset?>.filled(columns, null);
    for (var row = 0; row < rows; row++) {
      Offset? left;
      for (var column = 0; column < columns; column++) {
        final i = row * (columns + 1) + column;
        final a = corners[i] - level;
        final b = corners[i + 1] - level;
        final c = corners[i + columns + 1] - level;
        final d = corners[i + columns + 2] - level;
        final isHigh = a > 0;
        if (isHigh == b > 0 && isHigh == c > 0 && isHigh == d > 0) {
          below[column] = left = null;
          continue;
        }

        final x = origin.dx + column * size;
        final y = origin.dy + row * size;
        final endX = x + size;
        final endY = y + size;
        final bottom = row == 0
            ? _crossing(x, y, endX, y, a, b, level)
            : below[column];
        final start = column == 0
            ? _crossing(x, y, x, endY, a, c, level)
            : left;
        final right = _crossing(endX, y, endX, endY, b, d, level);
        final top = _crossing(x, endY, endX, endY, c, d, level);
        below[column] = top;
        left = right;
        final points = [?bottom, ?right, ?top, ?start];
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
    final edge = (fromX, fromY, toX, toY);
    if (_isBreak?.call(edge, from, to) ?? false) return null;
    final share = findCrossing(
      from,
      to,
      (share) =>
          _valueAt(
            fromX + (toX - fromX) * share,
            fromY + (toY - fromY) * share,
          ) -
          level,
      onBreak: _onBreak == null
          ? null
          : (low, high) => _onBreak(edge, low, high),
    );
    return share == null
        ? null
        : Offset(fromX + (toX - fromX) * share, fromY + (toY - fromY) * share);
  }
}

typedef _Edge = (double fromX, double fromY, double toX, double toY);

typedef _AtHeight = double Function(double z);

/// Slices at any height through a shape where a value is 0.
///
/// Only the height differs between slices, so they share everything else.
class ContourSlices {
  /// [_along] gives the value at every height above one grid position.
  ContourSlices(this.columns, this.rows, this._along)
    : _corners = [
        for (var row = 0; row <= rows; row++)
          for (var column = 0; column <= columns; column++)
            _along(column.toDouble(), row.toDouble()),
      ];

  final int columns;
  final int rows;
  final _AtHeight Function(double column, double row) _along;
  final List<_AtHeight> _corners;

  /// The values just before and after the break on an edge. Breaks such as those
  /// of tan(x) are at the same place in every slice.
  final Map<_Edge, (_AtHeight, _AtHeight)> _breaks = {};

  ContourGrid at(double z) {
    final corners = Float64List(_corners.length);
    for (var i = 0; i < corners.length; i++) {
      corners[i] = _corners[i](z);
    }
    return ContourGrid._slice(
      columns,
      rows,
      corners,
      (column, row) => _along(column, row)(z),
      (edge, from, to) {
        final sides = _breaks[edge];
        if (sides == null) return false;
        final limit = _crossingLimit(from, to);
        final before = sides.$1(z);
        final after = sides.$2(z);
        return (before > 0) == (from > 0) &&
            (after > 0) == (to > 0) &&
            before.abs() > limit &&
            after.abs() > limit;
      },
      (edge, low, high) {
        final (fromX, fromY, toX, toY) = edge;
        _AtHeight along(double share) => _along(
          fromX + (toX - fromX) * share,
          fromY + (toY - fromY) * share,
        );
        _breaks[edge] = (along(low), along(high));
      },
    );
  }
}

/// On the way to a break the value only grows, so it stays above this.
double _crossingLimit(double from, double to) =>
    math.min(from.abs(), to.abs()) * 0.9;

/// Finds where a value that is [from] at 0 and [to] at 1 crosses zero, as a
/// share of the way.
///
/// Returns null where the sign flips without passing zero, as at the breaks of
/// tan(x) and 1/x. [onBreak] then gets the shares just before and after it.
double? findCrossing(
  double from,
  double to,
  double Function(double share) valueAt, {
  void Function(double low, double high)? onBreak,
}) {
  final limit = _crossingLimit(from, to);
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
  if (value.isFinite) onBreak?.call(low, high);
  return null;
}
