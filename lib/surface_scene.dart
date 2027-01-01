import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'graph_model.dart';
import 'scene_frame.dart';

/// The equations of a [GraphModel] as a lit 3D scene.
///
/// Building a scene can take many frames, so it happens in the background. Until
/// a new one is ready, [frame] stays the previous one.
class SurfaceScene extends ChangeNotifier {
  /// [zoom] is the number of scene units per graph unit.
  SurfaceScene(this._model, this._zoom) {
    _model.addListener(_update);
    _zoom.addListener(_update);
  }

  final GraphModel _model;
  final ValueListenable<double> _zoom;

  SceneFrame get frame => _frame;
  SceneFrame _frame = SceneFrame.empty;

  /// Graphs are cut off this far above and below z = 0. Set to fit the screen.
  double get heightLimit => _heightLimit;
  double _heightLimit = 8;
  set heightLimit(double value) {
    if (value == _heightLimit) return;
    _heightLimit = value;
    _update();
  }

  bool _isStale = false;

  /// Measures how long the oldest change not on screen yet has been waiting.
  TimelineTask? _wait;
  bool _isBuilding = false;
  bool _isDisposed = false;

  SceneRequest get _request => (
    equations: [
      for (final item in _model.items)
        if (item.isDrawn) (source: item.equation!.source, color: item.color),
    ],
    values: _model.values,
    zoom: _zoom.value,
    turns: _model.turns,
    heightLimit: _heightLimit,
    showsRate: _model.options.contains(GraphOption.rate),
    hasShadow: _model.options.contains(GraphOption.shadow),
  );

  /// Builds one scene at a time. Changes that arrive meanwhile are combined into
  /// the next one.
  Future<void> _update() async {
    if (_model.space != GraphSpace.solid) return;
    _isStale = true;
    _wait ??= TimelineTask()..start('3D wait');
    if (_isBuilding) return;
    _isBuilding = true;
    try {
      while (_isStale && !_isDisposed) {
        _isStale = false;
        final wait = _wait;
        _wait = null;
        final build = TimelineTask()..start('3D build');
        final frame = await compute(buildSceneFrame, _request);
        build.finish();
        if (_isDisposed) return;
        _frame = frame;
        notifyListeners();
        SchedulerBinding.instance.addPostFrameCallback((_) => wait?.finish());
      }
    } finally {
      _isBuilding = false;
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _model.removeListener(_update);
    _zoom.removeListener(_update);
    super.dispose();
  }
}
