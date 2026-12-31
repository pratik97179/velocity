import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'equation.dart';
import 'graph_handle.dart';
import 'graph_model.dart';
import 'palette.dart';
import 'plane_painter.dart';
import 'surface_painter.dart';
import 'surface_scene.dart';

/// The graph itself: draws it, moves and zooms it, and holds its handles.
class GraphStage extends StatefulWidget {
  const GraphStage({
    super.key,
    required this.model,
    required this.progress,
    required this.stage,
    required this.labelSize,
    required this.onMovingChanged,
  });

  final GraphModel model;
  final Animation<double> progress;

  /// The part of the screen that no card covers.
  final Rect stage;
  final double labelSize;

  /// Called when the user starts and stops moving the graph.
  final ValueChanged<bool> onMovingChanged;

  @override
  State<GraphStage> createState() => _GraphStageState();
}

class _GraphStageState extends State<GraphStage> {
  final ValueNotifier<PlaneView> _view = ValueNotifier(const PlaneView());
  final ValueNotifier<Camera> _camera = ValueNotifier(const Camera());
  late final SurfaceScene _scene = SurfaceScene(widget.model);

  /// Fingers currently on the graph, by pointer id.
  final Map<int, Offset> _fingers = {};
  late Size _size;

  // Captured when a drag or pinch starts.
  late PlaneView _startView;
  late double _startDistance;
  late Offset _grabbedPoint;
  bool _scalesX = true;
  bool _scalesY = true;

  List<GraphHandle> _handles = const [];
  GraphHandle? _dragged;
  Timer? _settle;

  GraphModel get _model => widget.model;
  bool get _isFlat => _model.space == GraphSpace.flat;
  PlaneTransform get _transform =>
      PlaneTransform(_size, widget.stage, _view.value);
  Projection get _projection => Projection(_camera.value, widget.stage);

  @override
  void initState() {
    super.initState();
    for (final source in [_model, _view, _camera]) {
      source.addListener(_scheduleHandles);
    }
    _scheduleHandles();
  }

  @override
  void didUpdateWidget(GraphStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stage != widget.stage) _scheduleHandles();
  }

  @override
  void dispose() {
    _settle?.cancel();
    _model.removeListener(_scheduleHandles);
    _scene.dispose();
    _view.dispose();
    _camera.dispose();
    super.dispose();
  }

  /// Handles find a new place once the graph stops moving.
  void _scheduleHandles() {
    if (_dragged != null) return;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 160), () {
      setState(() => _handles = _pickHandles());
    });
  }

  List<GraphHandle> _pickHandles() {
    final item = _model.selected;
    if (item == null ||
        !item.isDrawn ||
        !_model.options.contains(GraphOption.handles)) {
      return const [];
    }
    return GraphHandle.pick(_model, _candidates(item.equation!), widget.stage);
  }

  List<Offset? Function(Values)> _candidates(Equation equation) {
    if (equation.kind == EquationKind.surface) {
      final xIndex = variableIndex('x');
      final yIndex = variableIndex('y');
      return [
        for (var x = -4.5; x <= 4.5; x += 0.75)
          for (var y = -4.5; y <= 4.5; y += 0.75)
            (values) {
              values[xIndex] = x;
              values[yIndex] = y;
              final z = equation.evaluate(values);
              return z.abs() <= Scene.maxHeight
                  ? _projection.project(x, y, z)
                  : null;
            },
      ];
    }
    PlaneCurve? curveOf(Values values) => PlaneCurve.of(
      equation,
      values,
      bounds: _transform.bounds,
      turns: _model.turns,
    );
    final curve = curveOf(_model.values);
    if (curve == null) return const [];
    return [
      for (var i = 0; i <= 160; i++)
        () {
          final input = curve.inputAt(i / 160);
          return (Values values) {
            final point = _transform.toCanvas(curveOf(values)!.pointAt(input));
            return point.isFinite ? point : null;
          };
        }(),
    ];
  }

  void _onScaleStart(ScaleStartDetails details) {
    widget.onMovingChanged(true);
    _startView = _view.value;
    _startDistance = _camera.value.distance;
    _grabbedPoint = _transform.toGraph(details.localFocalPoint);

    // The direction of a pinch picks the axis. A diagonal pinch scales both,
    // as does a trackpad pinch, which reports no finger positions.
    _scalesX = true;
    _scalesY = true;
    if (_fingers.length > 1) {
      final xs = _fingers.values.map((finger) => finger.dx);
      final ys = _fingers.values.map((finger) => finger.dy);
      final spreadX = xs.reduce(math.max) - xs.reduce(math.min);
      final spreadY = ys.reduce(math.max) - ys.reduce(math.min);
      _scalesX = spreadY < 2 * spreadX;
      _scalesY = spreadX < 2 * spreadY;
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_isFlat) {
      _movePlane(
        details.localFocalPoint,
        _scalesX ? _startView.zoomX * details.scale : _startView.zoomX,
        _scalesY ? _startView.zoomY * details.scale : _startView.zoomY,
      );
      return;
    }
    final camera = _camera.value;
    // Two fingers only zoom, because they rarely move evenly.
    final turn = details.pointerCount > 1
        ? Offset.zero
        : details.focalPointDelta;
    _camera.value = Camera(
      yaw: camera.yaw - turn.dx * 0.008,
      pitch: (camera.pitch + turn.dy * 0.006).clamp(
        Camera.minPitch,
        Camera.maxPitch,
      ),
      distance: (_startDistance / details.scale).clamp(
        Camera.minDistance,
        Camera.maxDistance,
      ),
    );
  }

  /// Zooms while keeping the grabbed point under the fingers.
  void _movePlane(Offset focalPoint, double zoomX, double zoomY) {
    final center = _view.value.center;
    zoomX = zoomX.clamp(PlaneView.minZoom, PlaneView.maxZoom);
    zoomY = zoomY.clamp(PlaneView.minZoom, PlaneView.maxZoom);
    final underFingers = PlaneTransform(
      _size,
      widget.stage,
      PlaneView(center: center, zoomX: zoomX, zoomY: zoomY),
    ).toGraph(focalPoint);
    _view.value = PlaneView(
      center: center + _grabbedPoint - underFingers,
      zoomX: zoomX,
      zoomY: zoomY,
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final factor = math.exp(-event.scrollDelta.dy * 0.0016);
    if (_isFlat) {
      _grabbedPoint = _transform.toGraph(event.localPosition);
      _movePlane(
        event.localPosition,
        _view.value.zoomX * factor,
        _view.value.zoomY * factor,
      );
    } else {
      final camera = _camera.value;
      _camera.value = Camera(
        yaw: camera.yaw,
        pitch: camera.pitch,
        distance: (camera.distance / factor).clamp(
          Camera.minDistance,
          Camera.maxDistance,
        ),
      );
    }
  }

  void _resetView() {
    if (_isFlat) {
      _view.value = const PlaneView();
    } else {
      _camera.value = const Camera();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              onPointerDown: (e) => _fingers[e.pointer] = e.localPosition,
              onPointerMove: (e) => _fingers[e.pointer] = e.localPosition,
              onPointerUp: (e) => _fingers.remove(e.pointer),
              onPointerCancel: (e) => _fingers.remove(e.pointer),
              onPointerSignal: _onPointerSignal,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                onDoubleTap: _resetView,
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onScaleEnd: (_) => widget.onMovingChanged(false),
                child: ListenableBuilder(
                  listenable: _model,
                  builder: (context, _) => RepaintBoundary(
                    child: CustomPaint(
                      painter: _isFlat
                          ? PlanePainter(
                              model: _model,
                              progress: widget.progress,
                              view: _view,
                              stage: widget.stage,
                              labelSize: widget.labelSize,
                            )
                          : SurfacePainter(
                              scene: _scene,
                              model: _model,
                              progress: widget.progress,
                              camera: _camera,
                              stage: widget.stage,
                              labelSize: widget.labelSize,
                            ),
                    ),
                  ),
                ),
              ),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([
                _model,
                _view,
                _camera,
                widget.progress,
              ]),
              builder: (context, _) => Stack(
                children: [
                  // Handles belong to the finished graph.
                  if (widget.progress.value >= 1)
                    for (final handle in _handles)
                      if (_model.selected?.equation?.parameters.contains(
                            handle.letter,
                          ) ??
                          false)
                        ?_buildHandle(handle),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget? _buildHandle(GraphHandle handle) {
    final point = handle.locate(_model.values);
    if (point == null) return null;
    final value = _model.parameters[handle.letter]!.value;
    const reach = 22.0;
    return Positioned(
      left: point.dx - reach,
      top: point.dy - reach,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => _dragged = handle,
        onPanUpdate: (details) {
          final box = context.findRenderObject()! as RenderBox;
          _model.setParameter(
            handle.letter,
            handle.solve(_model, box.globalToLocal(details.globalPosition)),
          );
        },
        onPanEnd: (_) => _endHandleDrag(),
        onPanCancel: _endHandleDrag,
        child: Row(
          children: [
            SizedBox.square(
              dimension: reach * 2,
              child: Center(
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: Palette.ground,
                    shape: BoxShape.circle,
                    border: Border.all(color: Palette.ink, width: 3),
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: const Offset(-8, -14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Palette.ground.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Text('${handle.letter} ${formatNumber(value)}'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _endHandleDrag() {
    _dragged = null;
    _scheduleHandles();
  }
}

/// Up to two decimals, without trailing zeros.
String formatNumber(double value) {
  final text = value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return text == '-0' ? '0' : text;
}
