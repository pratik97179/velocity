import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'equation.dart';
import 'graph_model.dart';
import 'graph_stage.dart';
import 'palette.dart';

/// A small padded card. Every card has the same height and only its width
/// follows the content.
class GraphCard extends StatelessWidget {
  const GraphCard({
    super.key,
    required this.child,
    this.color = Palette.card,
    this.height = GraphCard.defaultHeight,
    this.padding = const EdgeInsets.only(left: 4, right: 14),
    this.onTap,
  });

  static const double defaultHeight = 60;

  final Widget child;
  final Color color;
  final double height;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      // Material would otherwise reset the text to its own size.
      textStyle: DefaultTextStyle.of(context).style,
      color: color,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(height: height, padding: padding, child: child),
      ),
    );
  }
}

/// Play and progress. Tap the ring to play or pause, drag around it to move
/// through the drawing.
class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.animation,
    required this.onToggle,
    required this.onSeek,
    this.time,
  });

  final AnimationController animation;
  final VoidCallback onToggle;
  final ValueChanged<double> onSeek;

  /// The drawing time, where there is room for it.
  final Widget? time;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: GraphCard.defaultHeight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          AnimatedBuilder(
            animation: animation,
            builder: (context, _) => _ProgressRing(
              progress: animation.value,
              isPlaying: animation.isAnimating,
              onToggle: onToggle,
              onSeek: onSeek,
            ),
          ),
          if (time case final time?)
            GraphCard(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: time,
            ),
        ],
      ),
    );
  }
}

/// Sets how long drawing takes. Locked during a drawing, because a change
/// halfway would change its speed.
class DrawingTime extends StatelessWidget {
  const DrawingTime({super.key, required this.model, required this.animation});

  final GraphModel model;
  final AnimationController animation;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([model, animation]),
      builder: (context, _) {
        final isLocked = animation.isAnimating || animation.value < 1;
        Widget step(IconData icon, String label, int change) => IconButton(
          onPressed: isLocked
              ? null
              : () => model.setSeconds(model.seconds + change),
          icon: Icon(icon, size: 16),
          tooltip: label,
          color: Palette.soft,
          disabledColor: Palette.line,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 44),
          padding: EdgeInsets.zero,
        );
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.timer_outlined, size: 18, color: Palette.soft),
            step(Icons.remove, 'Shorter drawing time', -1),
            Text('${model.seconds}s'),
            step(Icons.add, 'Longer drawing time', 1),
          ],
        );
      },
    );
  }
}

class _ProgressRing extends StatelessWidget {
  const _ProgressRing({
    required this.progress,
    required this.isPlaying,
    required this.onToggle,
    required this.onSeek,
  });

  static const double _size = 58;

  final double progress;
  final bool isPlaying;
  final VoidCallback onToggle;
  final ValueChanged<double> onSeek;

  void _seek(Offset position) {
    final offset = position - const Offset(_size / 2, _size / 2);
    var value = (offset.direction / (2 * math.pi) + 0.25) % 1;
    // Stop at the top instead of wrapping from the end back to the start.
    if ((value - progress).abs() > 0.6) value = progress > 0.5 ? 1 : 0;
    onSeek(value);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: isPlaying ? 'Pause' : 'Play',
      value: '${(progress * 100).round()}% drawn',
      onIncrease: () => onSeek(math.min(progress + 0.05, 1)),
      onDecrease: () => onSeek(math.max(progress - 0.05, 0)),
      increasedValue: '${(math.min(progress + 0.05, 1) * 100).round()}% drawn',
      decreasedValue: '${(math.max(progress - 0.05, 0) * 100).round()}% drawn',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        onPanUpdate: (details) => _seek(details.localPosition),
        child: CustomPaint(
          size: const Size.square(_size),
          painter: _RingPainter(progress),
          child: SizedBox.square(
            dimension: _size,
            child: Icon(
              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: Palette.ink,
              size: 28,
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 4;
    const start = -math.pi / 2;
    final sweep = progress * 2 * math.pi;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    canvas
      // Keeps grid lines and curves from showing through the button.
      ..drawCircle(center, radius, Paint()..color = Palette.ground)
      ..drawCircle(center, radius, paint..color = Palette.active)
      ..drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        false,
        paint..color = Palette.ink,
      )
      ..drawCircle(
        center + Offset.fromDirection(start + sweep, radius),
        4,
        Paint()..color = Palette.ink,
      );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Shows an equation. The selected one can be edited and removed.
class EquationCard extends StatelessWidget {
  const EquationCard({super.key, required this.model, required this.item});

  /// Space around the card for the round remove button.
  static const double overhang = 9;

  final GraphModel model;
  final PlotItem item;

  @override
  Widget build(BuildContext context) {
    final isSelected = item == model.selected;
    final textColor = !item.isVisible
        ? Palette.dim
        : isSelected
        ? Palette.ink
        : Palette.soft;
    final card = GraphCard(
      color: isSelected ? Palette.cardSelected : Palette.card,
      onTap: isSelected ? null : () => model.select(item),
      child: Row(
        children: [
          IconButton(
            onPressed: () => model.toggleVisible(item),
            tooltip: item.isVisible ? 'Hide' : 'Show',
            icon: Icon(
              item.isVisible
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              size: 20,
              color: textColor,
            ),
          ),
          Expanded(
            child: isSelected
                ? _EquationField(
                    key: ObjectKey(item),
                    model: model,
                    item: item,
                    color: textColor,
                  )
                : Text(
                    item.source.isEmpty ? 'empty' : item.source,
                    style: TextStyle(color: textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
    return Stack(
      // Fill the column, so the button stays on the corner of the card.
      fit: StackFit.passthrough,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: overhang, right: overhang),
          child: card,
        ),
        if (isSelected)
          Positioned(
            top: 0,
            right: 0,
            child: Semantics(
              button: true,
              label: 'Remove equation',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => model.remove(item),
                // The touch area is larger than the circle.
                child: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.topRight,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Palette.line,
                      shape: BoxShape.circle,
                      border: Border.all(color: Palette.ground, width: 2),
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: Palette.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _EquationField extends StatefulWidget {
  const _EquationField({
    super.key,
    required this.model,
    required this.item,
    required this.color,
  });

  final GraphModel model;
  final PlotItem item;
  final Color color;

  @override
  State<_EquationField> createState() => _EquationFieldState();
}

class _EquationFieldState extends State<_EquationField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.item.source,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 90),
      child: TextField(
        controller: _controller,
        onChanged: (text) => widget.model.edit(widget.item, text),
        style: DefaultTextStyle.of(context).style.copyWith(color: widget.color),
        cursorColor: Palette.ink,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          border: InputBorder.none,
          isCollapsed: true,
          // The whole height of the card starts typing, not only the text.
          contentPadding: const EdgeInsets.symmetric(vertical: 18),
          hintText: widget.model.space == GraphSpace.flat
              ? 'y = x^2'
              : 'z = x^2',
          hintStyle: const TextStyle(color: Palette.dim),
        ),
      ),
    );
  }
}

/// An equation card with its own error message and sliders stacked above it.
class EquationColumn extends StatelessWidget {
  const EquationColumn({super.key, required this.model, required this.item});

  static const double _rowHeight = 48;
  static const double _gap = 6;
  static const double _sliderWidth = 236;

  /// Height one slider adds above an equation.
  static const double sliderExtent = _rowHeight + _gap;

  final GraphModel model;
  final PlotItem item;

  @override
  Widget build(BuildContext context) {
    final isSelected = item == model.selected;
    final error = item.error;
    final equation = item.equation;
    // Sliders of a hidden graph would change nothing on screen.
    final hasSliders = equation != null && (item.isVisible || isSelected);
    final rows = <Widget>[
      if (error != null && item.source.trim().isNotEmpty)
        GraphCard(
          height: _rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Text(
              error.message,
              style: TextStyle(
                color: error.isIncomplete ? Palette.soft : Palette.error,
              ),
            ),
          ),
        ),
      if (hasSliders) ...[
        for (final letter in equation.parameters)
          _SliderCard(
            key: ValueKey(letter),
            name: letter,
            value: model.parameters[letter]!.value,
            min: model.parameters[letter]!.min,
            max: model.parameters[letter]!.max,
            isSelected: isSelected,
            onChanged: (value) => model.setParameter(letter, value),
            onEntered: (value) =>
                model.setParameter(letter, value, widen: true),
          ),
        if (equation.kind == EquationKind.rOfTheta)
          _SliderCard(
            key: const ValueKey('turns'),
            name: 'turns',
            value: model.turns,
            min: GraphModel.minTurns,
            max: GraphModel.maxTurns,
            isSelected: isSelected,
            onChanged: (value) => model.setTurns((value * 4).round() / 4),
            onEntered: model.setTurns,
          ),
      ],
    ];
    // One width for the whole column, so it reads as a single unit.
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in rows)
            Padding(
              padding: EdgeInsets.only(
                right: EquationCard.overhang,
                bottom: row == rows.last ? 0 : _gap,
              ),
              child: row,
            ),
          EquationCard(model: model, item: item),
        ],
      ),
    );
  }
}

class _SliderCard extends StatefulWidget {
  const _SliderCard({
    super.key,
    required this.name,
    required this.value,
    required this.min,
    required this.max,
    required this.isSelected,
    required this.onChanged,
    required this.onEntered,
  });

  final String name;
  final double value;
  final double min;
  final double max;
  final bool isSelected;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onEntered;

  @override
  State<_SliderCard> createState() => _SliderCardState();
}

class _SliderCardState extends State<_SliderCard> {
  late final TextEditingController _number = TextEditingController(
    text: formatNumber(widget.value),
  );
  late final FocusNode _focus = FocusNode()..addListener(_onFocusChanged);

  @override
  void didUpdateWidget(_SliderCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus) _number.text = formatNumber(widget.value);
  }

  @override
  void dispose() {
    _focus.dispose();
    _number.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focus.hasFocus) {
      _number.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _number.text.length,
      );
      return;
    }
    final value = double.tryParse(_number.text.replaceAll('−', '-'));
    if (value != null && value.isFinite) widget.onEntered(value);
    _number.text = formatNumber(widget.value);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: EquationColumn._sliderWidth,
      child: GraphCard(
        color: widget.isSelected ? Palette.cardSelected : Palette.card,
        height: EquationColumn._rowHeight,
        padding: const EdgeInsets.only(left: 12, right: 8),
        child: Row(
          children: [
            Text(widget.name),
            Expanded(
              child: Slider(
                value: widget.value.clamp(widget.min, widget.max),
                min: widget.min,
                max: widget.max,
                onChanged: widget.onChanged,
                semanticFormatterCallback: (value) =>
                    '${widget.name} ${formatNumber(value)}',
              ),
            ),
            Container(
              width: 56,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Palette.well,
                borderRadius: BorderRadius.circular(7),
              ),
              child: TextField(
                controller: _number,
                focusNode: _focus,
                textAlign: TextAlign.center,
                style: DefaultTextStyle.of(context).style,
                cursorColor: Palette.ink,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                decoration: const InputDecoration.collapsed(hintText: ''),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Adds an equation from a ready-made example.
class AddButton extends StatelessWidget {
  const AddButton({super.key, required this.model});

  static const List<(IconData, String, GraphSpace, String)> _examples = [
    (Icons.show_chart_rounded, 'curve', GraphSpace.flat, 'y = x^2/4'),
    (Icons.filter_vintage_outlined, 'polar', GraphSpace.flat, 'r = 2sin(2θ)'),
    (Icons.circle_outlined, 'relation', GraphSpace.flat, 'x^2 + y^2 = 9'),
    (Icons.layers_outlined, 'surface', GraphSpace.solid, 'z = cos(x) + sin(y)'),
  ];

  final GraphModel model;

  @override
  Widget build(BuildContext context) {
    // The menu opens outside this widget, so it needs the style handed over.
    final textStyle = DefaultTextStyle.of(context).style;
    return PopupMenuButton<(IconData, String, GraphSpace, String)>(
      tooltip: 'Add equation',
      position: PopupMenuPosition.over,
      color: Palette.active,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: (example) => model.add(example.$3, example.$4),
      itemBuilder: (context) => [
        for (final example in _examples)
          PopupMenuItem(
            value: example,
            child: Row(
              spacing: 12,
              children: [
                Icon(example.$1, size: 20, color: Palette.ink),
                Text(example.$2, style: textStyle),
              ],
            ),
          ),
      ],
      child: const GraphCard(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: 11),
        child: Icon(Icons.add_rounded, size: 22, color: Palette.soft),
      ),
    );
  }
}

/// Switches between 2D and 3D and chooses what the graph shows.
class ViewCard extends StatelessWidget {
  const ViewCard({super.key, required this.model, this.narrowTime});

  final GraphModel model;

  /// On narrow screens the options move into a menu, together with the drawing
  /// time. Null on wide screens.
  final Widget? narrowTime;

  static const Map<GraphOption, (IconData, String)> _labels = {
    GraphOption.colour: (Icons.palette_outlined, 'colour'),
    GraphOption.grid: (Icons.grid_4x4_rounded, 'grid'),
    GraphOption.numbers: (Icons.tag_rounded, 'numbers'),
    GraphOption.shadow: (Icons.contrast_rounded, 'shadow'),
    GraphOption.mesh: (Icons.grid_on_rounded, 'mesh'),
    GraphOption.handles: (Icons.adjust_rounded, 'handles'),
  };

  List<GraphOption> get _available => model.space == GraphSpace.flat
      ? const [
          GraphOption.colour,
          GraphOption.grid,
          GraphOption.numbers,
          GraphOption.handles,
        ]
      : const [
          GraphOption.colour,
          GraphOption.shadow,
          GraphOption.mesh,
          GraphOption.numbers,
          GraphOption.handles,
        ];

  @override
  Widget build(BuildContext context) {
    final options = [
      for (final option in _available)
        _Choice(
          icon: _labels[option]!.$1,
          label: _labels[option]!.$2,
          isOn: model.options.contains(option),
          onTap: () => model.toggleOption(option),
        ),
    ];
    final spaces = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Palette.well,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (space, icon, label) in const [
            (GraphSpace.flat, Icons.show_chart_rounded, '2D'),
            (GraphSpace.solid, Icons.view_in_ar_rounded, '3D'),
          ])
            _Choice(
              icon: icon,
              label: label,
              isOn: model.space == space,
              onColor: Palette.ink,
              onTextColor: Palette.well,
              onTap: () => model.setSpace(space),
            ),
        ],
      ),
    );
    return GraphCard(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (narrowTime case final time?)
            _OptionsMenu(
              model: model,
              options: _available,
              labels: _labels,
              time: time,
            )
          else
            ...options,
          const SizedBox(width: 2),
          spaces,
        ],
      ),
    );
  }
}

/// The view options behind one button, for narrow screens.
class _OptionsMenu extends StatelessWidget {
  const _OptionsMenu({
    required this.model,
    required this.options,
    required this.labels,
    required this.time,
  });

  final GraphModel model;
  final List<GraphOption> options;
  final Map<GraphOption, (IconData, String)> labels;
  final Widget time;

  @override
  Widget build(BuildContext context) {
    // The menu opens outside this widget, so it needs the style handed over.
    final textStyle = DefaultTextStyle.of(context).style;
    return MenuAnchor(
      alignmentOffset: const Offset(-8, 14),
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Palette.card),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      menuChildren: [
        // The menu lives outside this widget, so it listens for itself.
        ListenableBuilder(
          listenable: model,
          builder: (context, _) => DefaultTextStyle(
            style: textStyle,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                for (final option in options)
                  _Choice(
                    icon: labels[option]!.$1,
                    label: labels[option]!.$2,
                    isOn: model.options.contains(option),
                    onTap: () => model.toggleOption(option),
                  ),
                Center(child: time),
              ],
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.tune_rounded, size: 22),
        color: Palette.ink,
        tooltip: 'View options',
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.label,
    required this.isOn,
    required this.onTap,
    this.onColor = Palette.active,
    this.onTextColor = Palette.ink,
  });

  final IconData icon;
  final String label;
  final bool isOn;
  final VoidCallback onTap;
  final Color onColor;
  final Color onTextColor;

  @override
  Widget build(BuildContext context) {
    final color = isOn ? onTextColor : Palette.dim;
    return Semantics(
      button: true,
      toggled: isOn,
      child: Material(
        textStyle: DefaultTextStyle.of(context).style,
        color: isOn ? onColor : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 7,
              children: [
                Icon(icon, size: 19, color: color),
                Text(label, style: TextStyle(color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Explains the colours.
class ColourLegend extends StatelessWidget {
  const ColourLegend({super.key, required this.space, required this.barWidth});

  final GraphSpace space;
  final double barWidth;

  @override
  Widget build(BuildContext context) {
    final (low, high) = switch (space) {
      GraphSpace.flat => ('slow', 'fast'),
      GraphSpace.solid => ('flat', 'steep'),
    };
    return DefaultTextStyle.merge(
      style: const TextStyle(color: Palette.soft),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(low),
          Container(
            width: barWidth,
            height: 8,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              gradient: const LinearGradient(colors: Palette.speed),
            ),
          ),
          Text(high),
        ],
      ),
    );
  }
}
