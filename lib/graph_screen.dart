import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cards.dart';
import 'equation_strip.dart';
import 'graph_model.dart';
import 'graph_stage.dart';
import 'palette.dart';

class GraphScreen extends StatefulWidget {
  const GraphScreen({super.key, required this.model});

  final GraphModel model;

  @override
  State<GraphScreen> createState() => _GraphScreenState();
}

class _GraphScreenState extends State<GraphScreen>
    with SingleTickerProviderStateMixin {
  static const double _margin = 12;
  static const double _gap = 8;
  static const double _topBarHeight = 48;
  static const double _narrowWidth = 760;

  /// A phone on its side is lower than this.
  static const double _shortHeight = 500;

  /// Graphs are static for now. This brings back the controls that draw them
  /// step by step.
  static const bool _hasAnimation = false;

  late final AnimationController _animation = AnimationController(
    vsync: this,
    value: 1,
  );
  late GraphSpace _space;
  bool _isMoving = false;

  GraphModel get _model => widget.model;

  @override
  void initState() {
    super.initState();
    _space = _model.space;
    _model.addListener(_onModelChanged);
    _animation.addStatusListener((_) => setState(() {}));
  }

  @override
  void dispose() {
    _model.removeListener(_onModelChanged);
    _animation.dispose();
    super.dispose();
  }

  void _onModelChanged() {
    // Switching between 2D and 3D shows the finished graph.
    if (_model.space != _space) {
      _space = _model.space;
      _animation.value = 1;
    }
  }

  void _togglePlay() {
    if (_animation.isAnimating) {
      // Stopping does not report a status change, so the button needs a rebuild.
      setState(_animation.stop);
      return;
    }
    _animation
      ..duration = Duration(seconds: _model.seconds)
      // Resume where it paused, or restart if the drawing is complete.
      ..forward(from: _animation.value >= 1 ? 0 : null);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final textStyle = TextStyle(
      fontFamily: 'Console',
      fontSize: sharpFontSize(18, media.devicePixelRatio),
      height: 4 / 3,
      color: Palette.ink,
    );
    return Scaffold(
      backgroundColor: Palette.ground,
      // Only the cards make room for the keyboard. The graph stays put.
      resizeToAvoidBottomInset: false,
      body: DefaultTextStyle(
        style: textStyle,
        child: ListenableBuilder(
          listenable: _model,
          builder: (context, _) => LayoutBuilder(
            builder: (context, constraints) => _buildContent(
              constraints.biggest,
              media,
              sharpFontSize(12, media.devicePixelRatio),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(Size size, MediaQueryData media, double labelSize) {
    final safe = media.padding;
    final safeWidth = size.width - safe.horizontal;
    final isNarrow = safeWidth < _narrowWidth;
    // A phone on its side has no height to spare, so the cards go next to the
    // graph instead of under it.
    final isSideways = size.height < _shortHeight && size.width > size.height;
    final dockWidth = isSideways ? math.min(safeWidth * 0.4, 320.0) : safeWidth;
    const card = GraphCard.defaultHeight;
    final top = safe.top + _margin;
    final bottom = safe.bottom + _margin;
    final hasSliders = _model.items.any(
      (item) => item.equation?.parameters.isNotEmpty ?? false,
    );
    final dockHeight =
        2 * (card + _gap) + (hasSliders ? EquationColumn.sliderExtent : 0);
    final stage = Rect.fromLTRB(
      safe.left + (isSideways ? dockWidth : 0),
      top + _topBarHeight + _gap,
      size.width - safe.right,
      size.height - bottom - (isSideways ? 0 : dockHeight),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: GraphStage(
            model: _model,
            progress: _animation,
            stage: stage,
            labelSize: labelSize,
            onMovingChanged: (value) => setState(() => _isMoving = value),
          ),
        ),
        // The cards step back while the graph is being moved.
        Positioned.fill(
          child: AnimatedOpacity(
            opacity: _isMoving ? 0.15 : 1,
            duration: const Duration(milliseconds: 200),
            child: Stack(
              children: [
                Positioned(
                  left: safe.left + _margin + 4,
                  top: top,
                  height: _topBarHeight,
                  child: IgnorePointer(
                    child: Visibility(
                      // Always in the tree, so that the widgets after it keep
                      // their state when it is hidden.
                      visible: _model.options.contains(GraphOption.rate),
                      child: Center(
                        child: ColourLegend(
                          model: _model,
                          barWidth: isNarrow ? 24 : 56,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: safe.right + _margin,
                  top: top,
                  child: ViewControls(
                    model: _model,
                    isNarrow: isNarrow,
                    time: _hasAnimation ? _buildTime() : null,
                  ),
                ),
                Positioned(
                  left: safe.left,
                  width: dockWidth,
                  bottom: media.viewInsets.bottom > 0
                      ? media.viewInsets.bottom + _gap
                      : bottom,
                  child: _buildDock(
                    isNarrow,
                    isPaged: isNarrow || isSideways,
                    isTyping: media.viewInsets.bottom > 0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTime() => DrawingTime(model: _model, animation: _animation);

  Widget _buildDock(
    bool isNarrow, {
    required bool isPaged,
    required bool isTyping,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: _gap,
      children: [
        EquationStrip(model: _model, isPaged: isPaged, margin: _margin),
        // The keyboard needs the room.
        if (!isTyping)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _margin),
            child: Row(
              spacing: _gap,
              children: [
                if (_hasAnimation)
                  PlayerControls(
                    time: isNarrow ? null : _buildTime(),
                    animation: _animation,
                    onToggle: _togglePlay,
                    onSeek: (value) => _animation.value = value,
                  ),
                Expanded(child: EquationPicker(model: _model)),
              ],
            ),
          ),
      ],
    );
  }
}
