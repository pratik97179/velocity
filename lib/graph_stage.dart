import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'equation.dart';
import 'graph_handle.dart';
import 'graph_model.dart';
import 'palette.dart';
import 'plane_painter.dart';
import 'plane_scene.dart';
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
  final ValueNotifier<Camera> _camera = ValueNotifier(Camera.upright());
  final ValueNotifier<double> _solidZoom = ValueNotifier(1);
  late final PlaneScene _planeScene = PlaneScene(widget.model, _view);
  late final SurfaceScene _scene = SurfaceScene(
    widget.model,
    _solidZoom,
    _camera,
  );
  late Size _size;

  // Captured when a drag or pinch starts.
  late double _startZoom;
  late double _startAngle;
  late Offset _grabbedPoint;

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
    _planeScene.dispose();
    _scene.dispose();
    _view.dispose();
    _camera.dispose();
    _solidZoom.dispose();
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
      // Its height map in 2D has no single point to hold on to.
      if (_isFlat) return const [];
      final xIndex = variableIndex('x');
      final yIndex = variableIndex('y');
      return [
        for (var x = -4.5; x <= 4.5; x += 0.75)
          for (var y = -4.5; y <= 4.5; y += 0.75)
            (values) {
              final zoom = _camera.value.zoom;
              values[xIndex] = x / zoom;
              values[yIndex] = y / zoom;
              final z = equation.evaluate(values) * zoom;
              return z.abs() <= _scene.heightLimit
                  ? _projection.project(x, y, z)
                  : null;
            },
      ];
    }
    PlaneCurve? curveOf(Values values) => PlaneCurve.of(
      equation,
      values,
      bounds: _isFlat
          ? _transform.bounds
          : Rect.fromCircle(
              center: Offset.zero,
              radius: 5 / _camera.value.zoom,
            ),
      turns: _model.turns,
    );
    final curve = curveOf(_model.values);
    if (curve == null) return const [];
    return [
      for (var i = 0; i <= 160; i++)
        () {
          final input = curve.inputAt(i / 160);
          return (Values values) {
            final point = curveOf(values)!.pointAt(input);
            if (!point.isFinite) return null;
            if (_isFlat) return _transform.toCanvas(point);
            final zoom = _camera.value.zoom;
            return _projection.project(point.dx * zoom, point.dy * zoom, 0);
          };
        }(),
    ];
  }

  void _onScaleStart(ScaleStartDetails details) {
    widget.onMovingChanged(true);
    _startZoom = _isFlat ? _view.value.zoom : _camera.value.zoom;
    _startAngle = _view.value.angle;
    _grabbedPoint = _transform.toGraph(details.localFocalPoint);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final zoom = _startZoom * details.scale;
    if (_isFlat) {
      _movePlane(
        details.localFocalPoint,
        zoom,
        _settledAngle(_startAngle + _intendedTwist(details.rotation)),
      );
      return;
    }
    // Two fingers only zoom, because they rarely move evenly.
    final isPinch = details.pointerCount > 1;
    _moveCamera(isPinch ? Offset.zero : details.focalPointDelta, zoom);
  }

  void _moveCamera(Offset turn, double zoom) {
    _setCamera(_camera.value.turned(turn).copyWith(zoom: zoom));
  }

  void _setCamera(Camera camera) {
    _camera.value = camera;
    _solidZoom.value = camera.zoom;
    _fitScene();
  }

  /// Makes the scene as tall as the screen, seen from where the camera is.
  void _fitScene() {
    final halfHeight = Projection.halfHeight(
      widget.stage,
      _camera.value.distance,
    );
    _scene.heightLimit = (halfHeight * 1.2).clamp(5.0, 16.0);
  }

  /// Fingers always twist a little while they pinch, so small twists do nothing.
  static double _intendedTwist(double twist) {
    const slack = 0.2;
    return twist.abs() <= slack ? 0 : twist - slack * twist.sign;
  }

  /// Makes it easy to end up exactly upright or on a side.
  static double _settledAngle(double angle) {
    const quarter = math.pi / 2;
    final nearest = (angle / quarter).round() * quarter;
    return (angle - nearest).abs() < 0.07 ? nearest : angle;
  }

  /// Zooms and turns while keeping the grabbed point under the fingers.
  void _movePlane(Offset focalPoint, double zoom, double angle) {
    final center = _view.value.center;
    zoom = zoom.clamp(PlaneView.minZoom, PlaneView.maxZoom);
    final underFingers = PlaneTransform(
      _size,
      widget.stage,
      PlaneView(center: center, zoom: zoom, angle: angle),
    ).toGraph(focalPoint);
    _view.value = PlaneView(
      center: center + _grabbedPoint - underFingers,
      zoom: zoom,
      angle: angle,
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final factor = math.exp(-event.scrollDelta.dy * 0.0016);
    if (_isFlat) {
      _grabbedPoint = _transform.toGraph(event.localPosition);
      _movePlane(
        event.localPosition,
        _view.value.zoom * factor,
        _view.value.angle,
      );
    } else {
      _moveCamera(Offset.zero, _camera.value.zoom * factor);
    }
  }

  void _resetView() {
    if (_isFlat) {
      _view.value = const PlaneView();
    } else {
      _setCamera(Camera.upright());
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        _planeScene.setLayout(_size, widget.stage);
        _fitScene();
        final controlInset = _size.width - widget.stage.right + 6;
        return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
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
                              scene: _planeScene,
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
            Positioned(
              right: controlInset,
              top: widget.stage.bottom - 50,
              child: IconButton(
                onPressed: _resetView,
                tooltip: 'Reset view',
                icon: const Icon(Icons.restart_alt_rounded, size: 22),
                style: IconButton.styleFrom(
                  backgroundColor: Palette.card,
                  foregroundColor: Palette.ink,
                  fixedSize: const Size.square(44),
                ),
              ),
            ),
            if (!_isFlat)
              Positioned(
                right: controlInset,
                top: widget.stage.top,
                height: widget.stage.height,
                child: Center(
                  child: _DistanceSlider(
                    camera: _camera,
                    length: (widget.stage.height - 160).clamp(60.0, 260.0),
                    onChanged: _setCamera,
                  ),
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

/// Moves the camera closer to the 3D scene (up) or further away (down).
class _DistanceSlider extends StatelessWidget {
  const _DistanceSlider({
    required this.camera,
    required this.length,
    required this.onChanged,
  });

  final ValueNotifier<Camera> camera;
  final double length;
  final ValueChanged<Camera> onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: camera,
      builder: (context, value, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.zoom_in_rounded, size: 20, color: Palette.ink),
          SizedBox(
            height: length,
            width: 44,
            child: RotatedBox(
              quarterTurns: 3,
              child: Slider(
                // Equal steps along the slider change the size equally.
                min: -math.log(Camera.maxDistance),
                max: -math.log(Camera.minDistance),
                value: -math.log(value.distance),
                onChanged: (position) =>
                    onChanged(value.copyWith(distance: math.exp(-position))),
                activeColor: Palette.soft,
                inactiveColor: Palette.soft,
                thumbColor: Palette.ink,
                semanticFormatterCallback: (position) =>
                    'Distance ${math.exp(-position).round()}',
              ),
            ),
          ),
          const Icon(Icons.zoom_out_rounded, size: 20, color: Palette.ink),
        ],
      ),
    );
  }
}
