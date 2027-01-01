import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'graph_model.dart';
import 'scene_builder.dart';
import 'scene_frame.dart';
import 'scene_mesh.dart';

/// The equations of a [GraphModel] as a lit 3D scene.
///
/// Building a scene can take many frames, so it happens in the background. Until
/// a new one is ready, [frame] stays the previous one. A moving scene has less
/// detail, because every frame draws all of it again.
class SurfaceScene extends ChangeNotifier {
  /// [zoom] is the number of scene units per graph unit, and [camera] changes
  /// whenever the scene is seen from somewhere else.
  SurfaceScene(this._model, this._zoom, this._camera) {
    _model.addListener(_update);
    _zoom.addListener(_update);
    _camera.addListener(_move);
  }

  static const Duration _rest = Duration(milliseconds: 150);

  final GraphModel _model;
  final ValueListenable<double> _zoom;
  final Listenable _camera;

  /// What to draw now.
  SceneFrame get frame => _isMoving ? _light : _full ?? _light;

  /// The newest scene with little detail.
  SceneFrame get light => _light;
  SceneFrame _light = SceneFrame.empty;

  /// The same scene in full detail, once it is ready.
  SceneFrame? _full;

  /// Graphs are cut off this far above and below z = 0. Set to fit the screen.
  double get heightLimit => _heightLimit;
  double _heightLimit = 8;
  set heightLimit(double value) {
    if (value == _heightLimit) return;
    _heightLimit = value;
    _update();
  }

  /// What the newest scene is built from, or will be.
  SceneRequest? _newest;
  bool _isStale = false;

  /// Measures how long the oldest change not on screen yet has been waiting.
  TimelineTask? _wait;
  bool _isBuilding = false;
  final SceneBuilder _builder = SceneBuilder();

  /// The build of the full scene, while there is one.
  SceneBuild? _detail;
  bool _isMoving = false;
  bool _isDisposed = false;
  Timer? _resting;

  SceneRequest _request(SceneDetail detail) => (
    equations: [
      for (final item in _model.items)
        if (item.isDrawn) (source: item.equation!.source, color: item.color),
    ],
    values: _model.values,
    zoom: _zoom.value,
    turns: _model.turns,
    heightLimit: _heightLimit,
    detail: detail,
    showsRate: _model.options.contains(GraphOption.rate),
    hasShadow: _model.options.contains(GraphOption.shadow),
  );

  static bool _isSame(SceneRequest a, SceneRequest? b) =>
      b != null &&
      listEquals(a.equations, b.equations) &&
      listEquals(a.values, b.values) &&
      a.zoom == b.zoom &&
      a.turns == b.turns &&
      a.heightLimit == b.heightLimit &&
      a.showsRate == b.showsRate &&
      a.hasShadow == b.hasShadow;

  void _move() {
    // The camera already asks for a new picture.
    _isMoving = true;
    _startResting();
  }

  void _startResting() {
    // It would slow down what is moving.
    _detail?.cancel();
    _detail = null;
    _resting?.cancel();
    _resting = Timer(_rest, () {
      if (_isMoving) {
        _isMoving = false;
        if (_full != null) notifyListeners();
      }
      _addDetail();
    });
  }

  /// Builds one scene at a time. Changes that arrive meanwhile are combined into
  /// the next one.
  Future<void> _update() async {
    if (_model.space != GraphSpace.solid) return;
    final request = _request(SceneDetail.light);
    if (_isSame(request, _newest)) return;
    _newest = request;
    _isStale = true;
    _startResting();
    _wait ??= TimelineTask()..start('3D wait');
    if (_isBuilding) return;
    _isBuilding = true;
    try {
      while (_isStale && !_isDisposed) {
        _isStale = false;
        final wait = _wait;
        _wait = null;
        final build = TimelineTask()..start('3D build');
        final frame = await _builder.build(_newest!).frame;
        build.finish();
        if (_isDisposed || frame == null) return;
        _light = frame;
        _full = null;
        notifyListeners();
        SchedulerBinding.instance.addPostFrameCallback((_) => wait?.finish());
      }
    } finally {
      _isBuilding = false;
    }
    await _addDetail();
  }

  /// Builds the scene in full detail if it is at rest and does not have it yet.
  Future<void> _addDetail() async {
    if (_isDisposed ||
        _isBuilding ||
        _detail != null ||
        _full != null ||
        (_resting?.isActive ?? false) ||
        _model.space != GraphSpace.solid) {
      return;
    }
    final marker = TimelineTask()..start('3D detail');
    final detail = _detail = _builder.build(_request(SceneDetail.full));
    final frame = await detail.frame;
    marker.finish();
    if (_detail == detail) _detail = null;
    if (_isDisposed || frame == null) return;
    _full = frame;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _builder.dispose();
    _resting?.cancel();
    _model.removeListener(_update);
    _zoom.removeListener(_update);
    _camera.removeListener(_move);
    super.dispose();
  }
}
