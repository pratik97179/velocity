import 'dart:async';
import 'dart:collection';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'equation.dart';
import 'graph_model.dart';
import 'plane_painter.dart';

/// The finished lines of one equation.
class PlaneDrawing {
  const PlaneDrawing(this.equation, this.transform, this.lines);

  final Equation equation;

  /// Where the lines were found. The view may have moved since.
  final PlaneTransform transform;

  /// Each line with its [LevelLines.position].
  final List<(double?, Path)> lines;
}

/// The 2D lines of every equation that has no drawing order.
///
/// Finding them can take many frames, so it happens in the background. Until
/// new lines are ready, the previous ones stay.
///
/// A graph that is dragged or turned keeps its lines in tiles, so only tiles
/// that come into view are new. Anything else finds all lines again. Details are
/// shown once the graph stops changing, because they are slow to find and draw.
class PlaneScene extends ChangeNotifier {
  PlaneScene(this._model, this._view) {
    _model.addListener(_update);
    _view.addListener(_update);
  }

  static const Duration _rest = Duration(milliseconds: 120);

  /// Graphs that take longer than this get fewer details.
  static const Duration _slow = Duration(milliseconds: 100);

  final GraphModel _model;
  final ValueListenable<PlaneView> _view;
  final _Workers _workers = _Workers();

  Map<PlotItem, PlaneDrawing> _drawings = {};
  PlaneDrawing? drawingOf(PlotItem item) => _drawings[item];

  /// Tiles that fit every view that only moved since [_traced].
  Map<PlotItem, _TileSet> _tiles = {};

  /// The input whose lines were last found all at once.
  _Input? _traced;

  Size _size = Size.zero;
  Rect _stage = Rect.zero;

  void setLayout(Size size, Rect stage) {
    if (size == _size && stage == _stage) return;
    _size = size;
    _stage = stage;
    _update();
  }

  _Input? _input;
  bool _isSlow = false;
  bool _isStale = false;
  bool _isBuilding = false;
  bool _isDisposed = false;
  Timer? _resting;

  /// Measures how long the oldest change not on screen yet has been waiting.
  TimelineTask? _wait;

  void _update() {
    if (_model.space != GraphSpace.flat || _size.isEmpty) return;
    final input = _Input(
      {
        for (final item in _model.items)
          if (item.isDrawn && _isTraced(item.equation!)) item: item.equation!,
      },
      _model.values,
      PlaneTransform(_size, _stage, _view.value),
    );
    if (input.isSameAs(_input)) return;
    _input = input;
    _isStale = true;
    _resting?.cancel();
    var needsLines = input.equations.isNotEmpty;
    if (input.isMoveOf(_traced)) {
      _showTiles(input.transform, isDetailed: false);
      needsLines = _tiles.values.any(
        (tiles) =>
            tiles.missing(tiles.plain, input.transform, margin: 1).isNotEmpty,
      );
    }
    if (needsLines) _wait ??= TimelineTask()..start('2D wait');
    _build();
  }

  static bool _isTraced(Equation equation) => switch (equation.kind) {
    EquationKind.implicit || EquationKind.surface || EquationKind.solid => true,
    _ => false,
  };

  /// Builds one version at a time. Changes that arrive meanwhile are combined
  /// into the next one.
  Future<void> _build() async {
    if (_isBuilding) return;
    _isBuilding = true;
    try {
      while (_isStale && !_isDisposed) {
        _isStale = false;
        final input = _input!;
        final wait = _wait;
        _wait = null;
        final build = wait == null ? null : (TimelineTask()..start('2D build'));
        if (input.isMoveOf(_traced)) {
          bool isCancelled() => _isDisposed || !_input!.isMoveOf(input);
          // Those on the screen first, and then those around it.
          for (final margin in [0, 1]) {
            await _fillTiles(
              input,
              isDetailed: false,
              margin: margin,
              isCancelled: isCancelled,
            );
            if (isCancelled()) break;
            if (_showTiles(_input!.transform, isDetailed: false)) {
              notifyListeners();
            }
          }
        } else {
          await _traceScreen(input);
        }
        build?.finish();
        if (wait != null) {
          SchedulerBinding.instance.addPostFrameCallback((_) => wait.finish());
        }
      }
    } finally {
      _isBuilding = false;
    }
    if (_isDisposed) return;
    _resting = Timer(_rest, _addDetails);
  }

  /// Finds every line on the screen and shows them together.
  Future<void> _traceScreen(_Input input) async {
    final watch = Stopwatch()..start();
    final screen = Offset.zero & input.transform.size;
    final tiles = <PlotItem, _TileSet>{};
    final drawings = <PlotItem, PlaneDrawing>{};
    Future<void> trace(PlotItem item, Equation equation) async {
      final cell = equation.kind == EquationKind.solid ? 8.0 : 6.0;
      final heights = await _findHeights(input, equation, cell);
      // Small parts keep fast and slow processor cores equally busy.
      final height = (64 / cell).round() * cell;
      final parts = await Future.wait([
        for (var top = 0.0; top < screen.height; top += height)
          _workers.run(_findLines, (
            source: equation.source,
            values: input.values,
            transform: input.transform,
            grid: LevelGrid(
              Rect.fromLTRB(
                0,
                top,
                screen.right,
                math.min(top + height, screen.bottom),
              ),
              cell,
            ),
            heights: heights,
          ), () => _isDisposed),
      ]);
      if (_isDisposed) return;
      tiles[item] = _TileSet(equation, input.transform, cell, heights);
      drawings[item] = PlaneDrawing(
        equation,
        input.transform,
        _joinTiles([for (final part in parts) _Tile(part!)]),
      );
    }

    await Future.wait([
      for (final MapEntry(key: item, value: equation)
          in input.equations.entries)
        trace(item, equation),
    ]);
    if (_isDisposed) return;
    _isSlow = watch.elapsed > _slow;
    _tiles = tiles;
    _traced = input;
    _drawings = drawings;
    notifyListeners();
  }

  Future<LevelHeights?> _findHeights(
    _Input input,
    Equation equation,
    double cell,
  ) async => equation.kind.usesHeight
      ? await _workers.run(_pickHeights, (
          source: equation.source,
          values: input.values,
          transform: input.transform,
          grid: LevelGrid(Offset.zero & input.transform.size, cell),
          heights: null,
        ), () => _isDisposed)
      : null;

  /// Finds the tiles that [input] still needs.
  Future<void> _fillTiles(
    _Input input, {
    required bool isDetailed,
    required int margin,
    required bool Function() isCancelled,
  }) async {
    Future<void> fill(_TileSet tiles, (int, int) place) async {
      final lines = await _workers.run(_findLines, (
        source: tiles.equation.source,
        values: input.values,
        transform: tiles.transform,
        grid: LevelGrid(tiles.areaOf(place), switch ((isDetailed, _isSlow)) {
          (false, _) => tiles.cell,
          (true, true) => 8,
          (true, false) => 4,
        }, split: isDetailed ? (_isSlow ? 4 : 2) : 1),
        heights: tiles.heights,
      ), isCancelled);
      if (lines != null) tiles.of(isDetailed)[place] = _Tile(lines);
    }

    await Future.wait([
      for (final tiles in _tiles.values)
        for (final place in tiles.missing(
          tiles.of(isDetailed),
          input.transform,
          margin: margin,
        ))
          fill(tiles, place),
    ]);
  }

  /// Joins the tiles on the screen into lines that are quick to draw. Returns
  /// whether any lines changed.
  bool _showTiles(PlaneTransform view, {required bool isDetailed}) {
    var hasChanged = false;
    for (final MapEntry(key: item, value: tiles) in _tiles.entries) {
      final places = tiles.placesIn(view, margin: 0);
      final ready = tiles.of(isDetailed);
      final onScreen = [for (final place in places) ?ready[place]];
      // The previous lines are better than a graph with holes.
      if (tiles.shown.isEmpty && onScreen.length < places.length) continue;
      if (listEquals(onScreen, tiles.shown)) continue;
      tiles.shown = onScreen;
      hasChanged = true;
      _drawings[item] = PlaneDrawing(
        tiles.equation,
        tiles.transform,
        _joinTiles(onScreen),
      );
    }
    return hasChanged;
  }

  static List<(double?, Path)> _joinTiles(List<_Tile> tiles) => [
    if (tiles.isNotEmpty)
      for (final (i, (position, _)) in tiles.first.lines.indexed)
        (
          position,
          tiles.fold(Path(), (path, tile) {
            final part = tile.lines[i].$2;
            if (part != null) path.addPath(part, Offset.zero);
            return path;
          }),
        ),
  ];

  /// Looks again with smaller cells, until something changes.
  Future<void> _addDetails() async {
    final input = _input!;
    bool isCancelled() => _isDisposed || input != _input;
    for (final MapEntry(key: item, value: tiles) in _tiles.entries.toList()) {
      if (tiles.equation.kind != EquationKind.surface) continue;
      // Its heights stay the same during a drag, and then suit the new place.
      final heights = await _findHeights(input, tiles.equation, tiles.cell);
      if (isCancelled()) return;
      if (_isClose(heights, tiles.heights)) continue;
      _tiles[item] = _TileSet(
        tiles.equation,
        tiles.transform,
        tiles.cell,
        heights,
      );
    }
    // Gets ready for a drag first.
    for (final isDetailed in [false, true]) {
      await _fillTiles(
        input,
        isDetailed: isDetailed,
        margin: isDetailed ? 0 : 1,
        isCancelled: isCancelled,
      );
      if (isCancelled()) return;
    }
    if (_showTiles(input.transform, isDetailed: true)) notifyListeners();
    for (final tiles in _tiles.values) {
      tiles.trim(input.transform);
    }
  }

  static bool _isClose(LevelHeights? a, LevelHeights? b) {
    if (a == null || b == null) return a == b;
    final slack = (b.high - b.low) * 0.05;
    return a.step == b.step &&
        (a.low - b.low).abs() < slack &&
        (a.high - b.high).abs() < slack;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _resting?.cancel();
    _model.removeListener(_update);
    _view.removeListener(_update);
    _workers.dispose();
    super.dispose();
  }
}

/// The lines in one square of the graph.
class _Tile {
  _Tile(List<LevelLines> levels)
    : lines = [
        for (final level in levels)
          (level.position, level.lines.isEmpty ? null : _pathOf(level.lines)),
      ];

  final List<(double?, Path?)> lines;
}

Path _pathOf(List<Float32List> lines) {
  final path = Path();
  addLines(path, lines);
  return path;
}

/// The tiles of one equation at one zoom. They are fixed to the graph, so they
/// stay right when it is dragged or turned.
class _TileSet {
  _TileSet(this.equation, PlaneTransform view, this.cell, this.heights)
    : transform = PlaneTransform(
        view.size,
        view.stage,
        PlaneView(center: view.view.center, zoom: view.view.zoom),
      );

  final Equation equation;

  /// Turns pixels of the tiles into graph units.
  final PlaneTransform transform;
  final double cell;
  final LevelHeights? heights;

  /// Tiles by column and row, for a moving graph and for one at rest.
  final Map<(int, int), _Tile> plain = {};
  final Map<(int, int), _Tile> detailed = {};

  Map<(int, int), _Tile> of(bool isDetailed) => isDetailed ? detailed : plain;

  /// What was last drawn.
  List<_Tile> shown = const [];

  double get _width => cell * 8;

  Rect areaOf((int, int) place) =>
      Offset(place.$1 * _width, place.$2 * _width) & Size.square(_width);

  /// Tiles on the screen, and [margin] more on every side.
  List<(int, int)> placesIn(PlaneTransform view, {required int margin}) {
    Offset toTiles(Offset pixel) =>
        transform.toCanvas(view.toGraph(pixel)) / _width;
    final screen = Offset.zero & view.size;
    final corners = [
      screen.topLeft,
      screen.topRight,
      screen.bottomLeft,
      screen.bottomRight,
    ].map(toTiles);
    final xs = corners.map((corner) => corner.dx);
    final ys = corners.map((corner) => corner.dy);
    final angle = view.view.angle;
    // How far a turned tile reaches from its middle.
    final reach = _width / 2 * (math.cos(angle).abs() + math.sin(angle).abs());
    final wanted = screen.inflate(reach + margin * _width);
    return [
      for (
        var row = ys.reduce(math.min).floor() - margin;
        row <= ys.reduce(math.max).floor() + margin;
        row++
      )
        for (
          var column = xs.reduce(math.min).floor() - margin;
          column <= xs.reduce(math.max).floor() + margin;
          column++
        )
          if (wanted.contains(
            view.toCanvas(transform.toGraph(areaOf((column, row)).center)),
          ))
            (column, row),
    ];
  }

  Iterable<(int, int)> missing(
    Map<(int, int), _Tile> tiles,
    PlaneTransform view, {
    required int margin,
  }) => placesIn(
    view,
    margin: margin,
  ).where((place) => !tiles.containsKey(place));

  /// Forgets the tiles farthest from the screen when there are too many.
  void trim(PlaneTransform view) {
    final needed = placesIn(view, margin: 1).length;
    final middle = view.size.center(Offset.zero);
    double distanceOf((int, int) place) =>
        (view.toCanvas(transform.toGraph(areaOf(place).center)) - middle)
            .distanceSquared;
    for (final tiles in [plain, detailed]) {
      if (tiles.length <= needed * 4) continue;
      final places = tiles.keys.toList()
        ..sort((a, b) => distanceOf(b).compareTo(distanceOf(a)));
      places.take(tiles.length - needed * 2).forEach(tiles.remove);
    }
  }
}

/// Everything the lines depend on.
class _Input {
  const _Input(this.equations, this.values, this.transform);

  final Map<PlotItem, Equation> equations;
  final Values values;
  final PlaneTransform transform;

  /// Whether the graph was only dragged or turned.
  bool isMoveOf(_Input? other) =>
      other != null &&
      mapEquals(equations, other.equations) &&
      listEquals(values, other.values) &&
      transform.size == other.transform.size &&
      transform.scale == other.transform.scale;

  bool isSameAs(_Input? other) =>
      isMoveOf(other) &&
      transform.stage == other!.transform.stage &&
      transform.view.center == other.transform.view.center &&
      transform.view.angle == other.transform.view.angle;
}

typedef _Job = ({
  String source,
  Values values,
  PlaneTransform transform,
  LevelGrid grid,
  LevelHeights? heights,
});

/// The equations each worker has read already.
final Map<String, Equation> _equations = {};

Equation _read(String source) {
  if (_equations.length > 50) _equations.clear();
  return _equations[source] ??= Equation.parse(source);
}

LevelHeights? _pickHeights(_Job job) => levelHeights(
  _read(job.source),
  job.values,
  job.transform.toGraph,
  job.grid,
);

List<LevelLines> _findLines(_Job job) => traceLevels(
  _read(job.source),
  job.values,
  job.transform.toGraph,
  job.grid,
  heights: job.heights,
);

typedef _Task = ({
  Object? Function() work,
  bool Function() isCancelled,
  Completer<Object?> result,
});

/// Background isolates that stay alive, because starting one for every frame
/// takes too long.
class _Workers {
  /// Leaves cores free for the app itself.
  static final int _count = (Platform.numberOfProcessors ~/ 2).clamp(1, 4);

  final Queue<_Task> _waiting = Queue();
  final List<SendPort> _idle = [];
  final List<Isolate> _isolates = [];
  final List<ReceivePort> _ports = [];
  bool _isStarted = false;
  bool _isDisposed = false;

  /// Returns null if [isCancelled] is true by the time a worker is free.
  Future<R?> run<R>(
    R? Function(_Job job) function,
    _Job job,
    bool Function() isCancelled,
  ) async {
    if (!_isStarted) {
      _isStarted = true;
      for (var i = 0; i < _count; i++) {
        unawaited(_start());
      }
    }
    final result = Completer<Object?>();
    _waiting.add((
      work: _bind(function, job),
      isCancelled: isCancelled,
      result: result,
    ));
    _next();
    return await result.future as R?;
  }

  /// Made here so that it holds on to nothing that cannot be sent.
  static Object? Function() _bind(Object? Function(_Job) function, _Job job) =>
      () => function(job);

  final Map<SendPort, _Task> _running = {};

  Future<void> _start() async {
    final port = ReceivePort();
    _ports.add(port);
    late final SendPort worker;
    port.listen((message) {
      if (message is SendPort) {
        worker = message;
      } else {
        final (value, error) = message as (Object?, String?);
        final result = _running.remove(worker)!.result;
        if (error == null) {
          result.complete(value);
        } else {
          result.completeError(StateError(error));
        }
      }
      _idle.add(worker);
      _next();
    });
    final isolate = await Isolate.spawn(
      _work,
      port.sendPort,
      debugName: '2D lines',
    );
    if (_isDisposed) {
      isolate.kill();
    } else {
      _isolates.add(isolate);
    }
  }

  void _next() {
    while (_waiting.isNotEmpty && !_isDisposed) {
      if (_waiting.first.isCancelled()) {
        _waiting.removeFirst().result.complete(null);
        continue;
      }
      if (_idle.isEmpty) return;
      final worker = _idle.removeLast();
      final task = _waiting.removeFirst();
      _running[worker] = task;
      worker.send(task.work);
    }
  }

  static void _work(SendPort results) {
    final port = ReceivePort();
    results.send(port.sendPort);
    port.listen((work) {
      try {
        results.send(((work as Object? Function())(), null));
      } catch (error, stack) {
        results.send((null, '$error\n$stack'));
      }
    });
  }

  void dispose() {
    _isDisposed = true;
    for (final port in _ports) {
      port.close();
    }
    for (final isolate in _isolates) {
      isolate.kill();
    }
  }
}
