import 'package:flutter/material.dart';

import 'cards.dart';
import 'equation_thumbnail.dart';
import 'graph_model.dart';
import 'palette.dart';

/// The equations, each with its sliders above it.
///
/// On narrow screens every equation fills the width and swiping snaps to the
/// next one, so no card is ever left cut off.
class EquationStrip extends StatefulWidget {
  const EquationStrip({
    super.key,
    required this.model,
    required this.isPaged,
    required this.margin,
  });

  final GraphModel model;
  final bool isPaged;
  final double margin;

  @override
  State<EquationStrip> createState() => _EquationStripState();
}

class _EquationStripState extends State<EquationStrip> {
  PlotItem? _shown;

  GraphModel get _model => widget.model;

  @override
  void initState() {
    super.initState();
    _shown = _model.selected;
    _model.addListener(_showSelected);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Turning the phone changes how wide a card is, and with that the place of
    // the selected one. A saved selection also starts out of view.
    MediaQuery.sizeOf(context);
    _scrollToShown(Duration.zero);
  }

  @override
  void dispose() {
    _model.removeListener(_showSelected);
    super.dispose();
  }

  void _showSelected() {
    final selected = _model.selected;
    if (selected == _shown) return;
    _shown = selected;
    _scrollToShown(const Duration(milliseconds: 250));
  }

  void _scrollToShown(Duration duration) {
    final shown = _shown;
    if (shown == null) return;
    // A new equation has no place on screen until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = GlobalObjectKey(shown).currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        duration: duration,
        curve: Curves.easeOut,
      );
    });
  }

  /// Selects the equation that a swipe ended on.
  bool _onScrollEnd(ScrollEndNotification notification) {
    final metrics = notification.metrics;
    if (!widget.isPaged || metrics.axis != Axis.horizontal) return false;
    final page = (metrics.pixels / metrics.viewportDimension).round();
    if (page >= 0 && page < _model.items.length) {
      final item = _model.items[page];
      if (item != _model.selected) {
        _shown = item;
        _model.select(item);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = [
          for (final item in _model.items)
            Container(
              key: GlobalObjectKey(item),
              width: widget.isPaged ? constraints.maxWidth : null,
              padding: widget.isPaged
                  // The remove button may reach into the margin.
                  ? EdgeInsets.only(
                      left: widget.margin,
                      right: widget.margin - EquationCard.overhang,
                    )
                  : null,
              child: EquationColumn(model: _model, item: item),
            ),
        ];
        return NotificationListener<ScrollEndNotification>(
          onNotification: _onScrollEnd,
          child: SizedBox(
            width: constraints.maxWidth,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: widget.isPaged ? const PageScrollPhysics() : null,
              padding: widget.isPaged
                  ? null
                  : EdgeInsets.symmetric(horizontal: widget.margin),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: columns,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A small drawing of every equation, to switch between them, and a button to
/// add one.
class EquationPicker extends StatelessWidget {
  const EquationPicker({super.key, required this.model});

  final GraphModel model;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 3,
      runSpacing: 3,
      children: [
        // One equation needs no switching.
        if (model.items.length > 1)
          for (final item in model.items)
            Semantics(
              button: true,
              selected: item == model.selected,
              label: item.source.isEmpty ? 'New equation' : item.source,
              child: GestureDetector(
                onTap: () => model.select(item),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      width: 2,
                      color: item == model.selected
                          ? Palette.ink
                          : Colors.transparent,
                    ),
                  ),
                  child: Opacity(
                    opacity: item.isVisible ? 1 : 0.4,
                    child: EquationThumbnail(model: model, item: item),
                  ),
                ),
              ),
            ),
        Padding(
          padding: const EdgeInsets.all(2),
          child: AddButton(model: model),
        ),
      ],
    );
  }
}
