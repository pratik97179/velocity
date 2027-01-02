import 'dart:async';
import 'dart:isolate';

import 'scene_frame.dart';
import 'scene_mesh.dart';
import 'workers.dart';

/// Builds scenes in a background isolate, which shares the work among others.
///
/// The isolate stays alive, because starting one for every scene takes too long.
class SceneBuilder {
  final ReceivePort _port = ReceivePort();
  final Map<int, Completer<SceneFrame?>> _results = {};
  Future<SendPort>? _isolate;
  int _count = 0;
  bool _isDisposed = false;

  SceneBuild build(SceneRequest request) {
    final id = _count++;
    final result = _results[id] = Completer();
    _send((id, request));
    return SceneBuild._(result.future, () {
      if (_results.remove(id) == null) return;
      result.complete(null);
      _send((id, null));
    });
  }

  Future<void> _send((int, SceneRequest?) message) async {
    final isolate = await (_isolate ??= _start());
    if (!_isDisposed) isolate.send(message);
  }

  Future<SendPort> _start() async {
    final ready = Completer<SendPort>();
    _port.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
        return;
      }
      final (id, frame, error) = message as (int, SceneFrame?, String?);
      final result = _results.remove(id);
      if (error == null) {
        result?.complete(frame);
      } else {
        result?.completeError(StateError(error));
      }
    });
    await Isolate.spawn(_run, _port.sendPort, debugName: '3D scene');
    return ready.future;
  }

  static void _run(SendPort results) {
    final port = ReceivePort();
    final workers = Workers();
    final running = <int>{};
    results.send(port.sendPort);
    port.listen((message) async {
      if (message == null) {
        running.clear();
        workers.dispose();
        port.close();
        return;
      }
      final (id, request) = message as (int, SceneRequest?);
      if (request == null) {
        running.remove(id);
        return;
      }
      running.add(id);
      try {
        final frame = await buildSceneFrame(
          request,
          // A moving scene needs the other processor cores to draw it.
          request.detail == SceneDetail.light ? null : workers,
          () => !running.contains(id),
        );
        results.send((id, frame, null));
      } catch (error, stack) {
        results.send((id, null, '$error\n$stack'));
      } finally {
        running.remove(id);
      }
    });
  }

  void dispose() {
    _isDisposed = true;
    final isolate = _isolate;
    if (isolate == null) {
      _port.close();
    } else {
      isolate.then((isolate) {
        isolate.send(null);
        _port.close();
      });
    }
    for (final result in _results.values) {
      result.complete(null);
    }
    _results.clear();
  }
}

/// A scene that is being built.
class SceneBuild {
  const SceneBuild._(this.frame, this.cancel);

  /// Null if it was cancelled.
  final Future<SceneFrame?> frame;
  final void Function() cancel;
}
