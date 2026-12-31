import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cosine_painter.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Let the graph extend behind the status and navigation bars.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Cosine wave',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      // Transparent system bars with dark icons, to suit the light graph.
      home: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
        child: const CosineScreen(),
      ),
    );
  }
}

class CosineScreen extends StatefulWidget {
  const CosineScreen({super.key});

  @override
  State<CosineScreen> createState() => _CosineScreenState();
}

class _CosineScreenState extends State<CosineScreen>
    with SingleTickerProviderStateMixin {
  /// Two full periods of cos(x).
  static const double _xMax = 4 * math.pi;

  static const int _minSeconds = 1;
  static const int _maxSeconds = 10;

  static const double _minZoom = 0.2;
  static const double _maxZoom = 20;

  final ValueNotifier<GraphView> _view = ValueNotifier(
    const GraphView(center: Offset(_xMax / 2, 0)),
  );

  /// Fingers currently on the graph, by pointer id.
  final Map<int, Offset> _fingers = {};

  // Captured when a drag or pinch starts.
  late GraphView _startView;
  late Offset _grabbedPoint;
  late bool _scalesX;
  late bool _scalesY;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  @override
  void initState() {
    super.initState();
    // Switch the button back to "play" when the wave finishes.
    _controller.addStatusListener((status) {
      if (status.isCompleted) setState(() {});
    });
  }

  /// True from pressing play until the curves finish, including while paused.
  bool get _isRunning =>
      _controller.isAnimating ||
      (_controller.value > 0 && !_controller.isCompleted);

  void _setSeconds(double seconds) {
    setState(() => _controller.duration = Duration(seconds: seconds.round()));
  }

  void _togglePlay() {
    setState(() {
      if (_controller.isAnimating) {
        _controller.stop();
      } else {
        // Resume where it paused, or restart if the wave is complete.
        _controller.forward(from: _controller.isCompleted ? 0 : null);
      }
    });
  }

  void _onScaleStart(ScaleStartDetails details, Size size) {
    _startView = _view.value;

    // The direction of the pinch picks the axis. A diagonal pinch scales both,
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

    _grabbedPoint = GraphTransform(
      size,
      _view.value,
      _xMax,
    ).toGraph(details.localFocalPoint);
  }

  void _onScaleUpdate(ScaleUpdateDetails details, Size size) {
    double scaled(double zoom) =>
        (zoom * details.scale).clamp(_minZoom, _maxZoom);
    final zoomX = _scalesX ? scaled(_startView.zoomX) : _startView.zoomX;
    final zoomY = _scalesY ? scaled(_startView.zoomY) : _startView.zoomY;
    final center = _view.value.center;
    final underFingers = GraphTransform(
      size,
      GraphView(center: center, zoomX: zoomX, zoomY: zoomY),
      _xMax,
    ).toGraph(details.localFocalPoint);

    // Shift the view so the grabbed point stays under the fingers.
    _view.value = GraphView(
      center: center + _grabbedPoint - underFingers,
      zoomX: zoomX,
      zoomY: zoomY,
    );
  }

  @override
  void dispose() {
    _view.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final seconds = _controller.duration!.inSeconds;

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        onPressed: _togglePlay,
        tooltip: _controller.isAnimating ? 'Pause' : 'Play',
        child: Icon(_controller.isAnimating ? Icons.pause : Icons.play_arrow),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final graph = Listener(
            onPointerDown: (e) => _fingers[e.pointer] = e.localPosition,
            onPointerMove: (e) => _fingers[e.pointer] = e.localPosition,
            onPointerUp: (e) => _fingers.remove(e.pointer),
            onPointerCancel: (e) => _fingers.remove(e.pointer),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (details) => _onScaleStart(details, size),
              onScaleUpdate: (details) => _onScaleUpdate(details, size),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: GridPainter(
                      view: _view,
                      xMax: _xMax,
                      axisColor: colors.outline,
                      gridColor: colors.outlineVariant,
                      labelColor: colors.onSurface.withValues(alpha: 0.5),
                      safeArea: MediaQuery.paddingOf(context),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: CosinePainter(
                        progress: _controller,
                        view: _view,
                        xMax: _xMax,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
          return Stack(
            children: [
              Positioned.fill(child: graph),
              Positioned(
                left: 16,
                right: 88, // Leaves room for the play button.
                bottom: MediaQuery.paddingOf(context).bottom + 16,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Slider(
                            value: seconds.toDouble(),
                            min: _minSeconds.toDouble(),
                            max: _maxSeconds.toDouble(),
                            divisions: _maxSeconds - _minSeconds,
                            semanticFormatterCallback: (value) =>
                                '${value.round()} seconds',
                            onChanged: _isRunning ? null : _setSeconds,
                          ),
                        ),
                        Text('$seconds s'),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
