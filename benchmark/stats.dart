import 'dart:math' as math;

/// What each measurement means, in the order it is shown. Lower is better for
/// all of them.
const Map<String, String> measures = {
  'ui.p50': 'Typical frame, calculating (ms)',
  'ui.p90': 'Heavy frames, calculating (ms)',
  'ui.p99': 'Slow frames, calculating (ms)',
  'ui.worst': 'Worst frame, calculating (ms)',
  'raster.p50': 'Typical frame, drawing (ms)',
  'raster.p99': 'Slow frames, drawing (ms)',
  'missed': 'Frames shown late (%)',
  'wait.p50': 'Typical wait for a new 3D graph (ms)',
  'wait.p90': 'Long wait for a new 3D graph (ms)',
  'build.p50': 'Building a 3D graph (ms)',
  'wait2d.p50': 'Typical wait for new 2D lines (ms)',
  'wait2d.p90': 'Long wait for new 2D lines (ms)',
  'build2d.p50': 'Finding 2D lines (ms)',
  'contours.p50': 'Drawing 2D lines of one graph (ms)',
  'parse.p90': 'Reading an equation (ms)',
  'touch.p99': 'Touches handled late (ms)',
  'cleanups': 'Memory clean-ups',
  'memory': 'Memory in use afterwards (MB)',
};

/// Reduces one replay to the numbers in [measures].
Map<String, double> summarize(
  Map<String, Object?> replay,
  List<Map<String, Object?>> timeline, {
  required double refreshRate,
  required double memory,
}) {
  final ui = _milliseconds(replay['ui']);
  final raster = _milliseconds(replay['raster']);
  final budget = 1000 / refreshRate;
  var missed = 0;
  for (var i = 0; i < ui.length; i++) {
    if (ui[i] > budget || raster[i] > budget) missed++;
  }
  final result = <String, double>{
    'frames': ui.length.toDouble(),
    'missed': ui.isEmpty ? 0 : missed / ui.length * 100,
    'memory': memory,
    'cleanups': timeline
        .where(
          (event) =>
              event['ph'] != 'E' &&
              (event['name'] == 'CollectNewGeneration' ||
                  event['name'] == 'CollectOldGeneration'),
        )
        .length
        .toDouble(),
  };
  void add(String name, List<double> values, List<int> shares) {
    if (values.isEmpty) return;
    for (final share in shares) {
      result['$name.p$share'] = percentile(values, share / 100);
    }
    result['$name.worst'] = values.reduce(math.max);
  }

  add('ui', ui, [50, 90, 99]);
  add('raster', raster, [50, 90, 99]);
  add('wait', durations(timeline, '3D wait'), [50, 90]);
  add('build', durations(timeline, '3D build'), [50, 90]);
  add('wait2d', durations(timeline, '2D wait'), [50, 90]);
  add('build2d', durations(timeline, '2D build'), [50, 90]);
  add('contours', durations(timeline, '2D contours'), [50, 90]);
  add('parse', durations(timeline, 'Parse equation'), [50, 90]);
  add('touch', _milliseconds(replay['late']), [50, 99]);
  return result;
}

List<double> _milliseconds(Object? values) => [
  for (final value in (values! as List).cast<num>()) value / 1000,
];

/// How long every marker called [name] lasted, in milliseconds.
List<double> durations(List<Map<String, Object?>> timeline, String name) {
  final events = timeline.where((event) => event['name'] == name).toList()
    ..sort((a, b) => (a['ts']! as num).compareTo(b['ts']! as num));
  final open = <Object?, List<num>>{};
  final result = <double>[];
  for (final event in events) {
    final time = event['ts']! as num;
    // Markers that overlap carry an id. Others nest within their thread.
    final key = event['id'] ?? event['tid'];
    switch (event['ph']) {
      case 'X':
        result.add((event['dur']! as num) / 1000);
      case 'B' || 'b':
        (open[key] ??= []).add(time);
      case 'E' || 'e' when open[key]?.isNotEmpty ?? false:
        result.add((time - open[key]!.removeLast()) / 1000);
    }
  }
  return result;
}

double percentile(List<double> values, double share) {
  final sorted = [...values]..sort();
  return sorted[((sorted.length - 1) * share).round()];
}

double median(List<double> values) => percentile(values, 0.5);

/// How much repeated runs differ, as a share of their median.
double noise(List<double> values) {
  final middle = median(values);
  if (values.length < 2 || middle == 0) return 0;
  final mean = values.reduce((a, b) => a + b) / values.length;
  final squares = values.map((value) => (value - mean) * (value - mean));
  final spread = math.sqrt(
    squares.reduce((a, b) => a + b) / (values.length - 1),
  );
  return spread / middle;
}

/// Changes smaller than this are not worth reporting, in the unit of the
/// measurement.
const double _tiny = 0.3;

/// Compares two sets of runs and says whether the difference is real.
({double before, double after, double limit, String verdict}) judge(
  List<double> before,
  List<double> after,
) {
  final (from, to) = (median(before), median(after));
  final limit = math.max<double>(
    0.1,
    2 * math.max(noise(before), noise(after)),
  );
  final change = from == 0 ? (to == 0 ? 0.0 : double.infinity) : to / from - 1;
  final isEnough = before.length >= 3 && after.length >= 3;
  final verdict = !isEnough
      ? 'needs 3 runs'
      : (to - from).abs() < _tiny || change.abs() <= limit
      ? 'same'
      : change > 0
      ? 'SLOWER'
      : 'faster';
  return (before: from, after: to, limit: limit, verdict: verdict);
}

/// Whether a replay ended where the recording did. Allows for tiny differences
/// in timing.
bool matches(Object? a, Object? b) => switch ((a, b)) {
  (final num a, final num b) => (a - b).abs() <= 0.02 * math.max(1, a.abs()),
  (final List<Object?> a, final List<Object?> b) =>
    a.length == b.length &&
        [for (var i = 0; i < a.length; i++) matches(a[i], b[i])]
            .every((same) => same),
  (final Map<String, Object?> a, final Map<String, Object?> b) =>
    a.length == b.length && a.keys.every((key) => matches(a[key], b[key])),
  _ => a == b,
};
