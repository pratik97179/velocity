import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maths/graph_model.dart';
import 'package:maths/main.dart';
import 'package:maths/plane_painter.dart';
import 'package:maths/surface_painter.dart';

/// The real app, plus a way for the computer to record and replay touches.
///
/// It never reads or writes the equations saved on the phone.
void main() {
  final recorder = _RecordingBinding();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final model = ValueNotifier(GraphModel());
  runApp(
    ValueListenableBuilder(
      valueListenable: model,
      // A new key starts the whole app from scratch.
      builder: (context, value, _) => KeyedSubtree(
        key: ObjectKey(value),
        child: MyApp(model: value),
      ),
    ),
  );

  void command(
    String name,
    FutureOr<Object?> Function(Map<String, String> options) run,
  ) {
    registerExtension('ext.benchmark.$name', (_, options) async {
      try {
        return ServiceExtensionResponse.result(
          jsonEncode({'value': await run(options)}),
        );
      } on Object catch (error, stack) {
        return ServiceExtensionResponse.error(
          ServiceExtensionResponse.extensionError,
          '$error\n$stack',
        );
      }
    });
  }

  command('info', (_) => _info());
  command('prepare', (options) {
    final start = GraphModel();
    start.items.clear();
    for (final source in jsonDecode(options['equations']!) as List) {
      start.add();
      start.edit(start.selected!, source as String);
    }
    if (options['is3D'] == 'true') start.setSpace(GraphSpace.solid);
    return start.toJson();
  });
  command('open', (options) async {
    final json = jsonDecode(options['model']!) as Map<String, Object?>;
    model.value = GraphModel.fromJson(json);
    // Leaves time for the first 3D scene.
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    return null;
  });
  command('startRecording', (_) => recorder.start());
  command('stopRecording', (_) => {...recorder.stop(), 'end': _state(model)});
  command('replay', (options) async {
    final recording = jsonDecode(options['recording']!) as Map<String, Object?>;
    final result = await _replay(recorder, recording);
    return {...result, 'end': _state(model)};
  });
}

/// Keeps every touch and text change while recording.
class _RecordingBinding extends WidgetsFlutterBinding {
  _RecordingBinding() {
    addPersistentFrameCallback((_) => _noteText());
  }

  Stopwatch? _clock;
  final List<Map<String, Object?>> _touches = [];
  final List<Map<String, Object?>> _texts = [];

  /// Turns the time of a touch into the time since the recording started.
  int? _offset;
  TextEditingValue? _lastText;

  void start() {
    _touches.clear();
    _texts.clear();
    _offset = null;
    _lastText = _field?.textEditingValue;
    _clock = Stopwatch()..start();
  }

  Map<String, Object?> stop() {
    final length = _clock!.elapsedMicroseconds;
    _clock = null;
    return {'length': length, 'touches': _touches, 'texts': _texts};
  }

  @override
  void handlePointerEvent(PointerEvent event) {
    final clock = _clock;
    final type = _types.entries
        .where((entry) => entry.value(event))
        .firstOrNull
        ?.key;
    if (clock != null && type != null) {
      final time = event.timeStamp.inMicroseconds;
      _offset ??= clock.elapsedMicroseconds - time;
      _touches.add({
        'at': time + _offset!,
        'type': type,
        'pointer': event.pointer,
        'device': event.device,
        'x': event.position.dx,
        'y': event.position.dy,
        'dx': event.delta.dx,
        'dy': event.delta.dy,
      });
    }
    super.handlePointerEvent(event);
  }

  static final Map<String, bool Function(PointerEvent)> _types = {
    'added': (event) => event is PointerAddedEvent,
    'down': (event) => event is PointerDownEvent,
    'move': (event) => event is PointerMoveEvent,
    'up': (event) => event is PointerUpEvent,
    'cancel': (event) => event is PointerCancelEvent,
    'removed': (event) => event is PointerRemovedEvent,
  };

  static EditableTextState? get _field => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorStateOfType<EditableTextState>();

  /// The phone's keyboard is not part of the app, so its effect is kept instead
  /// of its touches.
  void _noteText() {
    final clock = _clock;
    if (clock == null) return;
    final value = _field?.textEditingValue;
    if (value == _lastText) return;
    _lastText = value;
    _texts.add({'at': clock.elapsedMicroseconds, 'value': value?.toJSON()});
  }

  void applyText(Map<String, Object?>? value) {
    if (value == null) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    _field?.updateEditingValue(TextEditingValue.fromJSON(value));
  }
}

Map<String, Object?> _info() {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  return {
    'system': Platform.operatingSystem,
    'version': Platform.operatingSystemVersion,
    'refreshRate': view.display.refreshRate,
    'screen': [
      view.physicalSize.width,
      view.physicalSize.height,
      view.devicePixelRatio,
      view.padding.left,
      view.padding.top,
      view.padding.right,
      view.padding.bottom,
    ],
  };
}

/// What is on screen, to check that a replay ends where the recording did.
Map<String, Object?> _state(ValueNotifier<GraphModel> model) {
  List<double>? view;
  void search(Element element) {
    final widget = element.widget;
    if (widget is CustomPaint) {
      final painter = widget.painter;
      if (painter is PlanePainter) {
        final value = painter.view.value;
        view = [value.center.dx, value.center.dy, value.zoom, value.angle];
      } else if (painter is SurfacePainter) {
        final camera = painter.camera.value;
        view = [
          for (final side in [camera.right, camera.up]) ...[
            side.x,
            side.y,
            side.z,
          ],
          camera.zoom,
          camera.distance,
        ];
      }
    }
    element.visitChildren(search);
  }

  WidgetsBinding.instance.rootElement!.visitChildren(search);
  return {'model': model.value.toJson(), 'view': view};
}

Future<Map<String, Object?>> _replay(
  _RecordingBinding binding,
  Map<String, Object?> recording,
) async {
  final touches = (recording['touches'] as List).cast<Map<String, Object?>>();
  final texts = (recording['texts'] as List).cast<Map<String, Object?>>();
  final frames = <FrameTiming>[];
  final timings = frames.addAll;
  SchedulerBinding.instance.addTimingsCallback(timings);

  final length = Duration(microseconds: recording['length'] as int);
  final ending = Future<void>.delayed(length);
  for (final text in texts) {
    Timer(
      Duration(microseconds: text['at'] as int),
      () => binding.applyText(text['value'] as Map<String, Object?>?),
    );
  }
  var late = const <Duration>[];
  if (touches.isNotEmpty) {
    // Times count from the first record, so an empty one marks the start.
    late = await LiveWidgetController(binding).handlePointerEventRecord([
      PointerEventRecord(Duration.zero, const []),
      for (final touch in touches)
        PointerEventRecord(Duration(microseconds: touch['at'] as int), [
          _touch(touch),
        ]),
    ]);
  }
  await ending;
  // Frame times arrive in batches, and the last 3D scene may still be coming.
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  SchedulerBinding.instance.removeTimingsCallback(timings);
  return {
    'ui': [for (final frame in frames) frame.buildDuration.inMicroseconds],
    'raster': [for (final frame in frames) frame.rasterDuration.inMicroseconds],
    'late': [for (final delay in late) delay.inMicroseconds],
  };
}

PointerEvent _touch(Map<String, Object?> touch) {
  final timeStamp = Duration(microseconds: touch['at'] as int);
  final pointer = touch['pointer'] as int;
  final device = touch['device'] as int;
  double number(String key) => (touch[key] as num).toDouble();
  final position = Offset(number('x'), number('y'));
  return switch (touch['type']) {
    'added' => PointerAddedEvent(
      timeStamp: timeStamp,
      pointer: pointer,
      device: device,
      position: position,
    ),
    'down' => PointerDownEvent(
      timeStamp: timeStamp,
      pointer: pointer,
      device: device,
      position: position,
    ),
    'move' => PointerMoveEvent(
      timeStamp: timeStamp,
      pointer: pointer,
      device: device,
      position: position,
      delta: Offset(number('dx'), number('dy')),
    ),
    'up' => PointerUpEvent(
      timeStamp: timeStamp,
      pointer: pointer,
      device: device,
      position: position,
    ),
    'cancel' => PointerCancelEvent(
      timeStamp: timeStamp,
      pointer: pointer,
      device: device,
      position: position,
    ),
    _ => PointerRemovedEvent(
      timeStamp: timeStamp,
      pointer: pointer,
      device: device,
      position: position,
    ),
  };
}
