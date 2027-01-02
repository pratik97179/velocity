import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

typedef _Task = ({
  Object? Function() work,
  bool Function() isCancelled,
  Completer<Object?> result,
});

/// Background isolates that stay alive, because starting one for every frame
/// takes too long.
class Workers {
  /// Leaves cores free for the app itself.
  static final int _count = (Platform.numberOfProcessors ~/ 2).clamp(1, 4);

  final Queue<_Task> _waiting = Queue();
  final List<SendPort> _idle = [];
  final List<Isolate> _isolates = [];
  final List<ReceivePort> _ports = [];
  bool _isStarted = false;
  bool _isDisposed = false;

  /// Returns null if [isCancelled] is true by the time a worker is free.
  Future<R?> run<J, R>(
    R? Function(J job) function,
    J job,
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
  static Object? Function() _bind<J>(Object? Function(J) function, J job) =>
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
      debugName: 'Worker',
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
