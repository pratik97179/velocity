import 'dart:developer';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'equation.dart';
import 'palette.dart';

/// Two ways to look at the same equations.
enum GraphSpace { flat, solid }

/// What the user can show or hide on the graph.
enum GraphOption { rate, grid, numbers, shadow, mesh, handles }

/// One equation card.
class PlotItem {
  PlotItem(this.source, this.color) {
    _parse();
  }

  String source;

  /// Tells this graph apart from the others.
  final Color color;
  bool isVisible = true;

  /// The last valid version, kept while the text is only half typed.
  Equation? equation;
  EquationException? error;

  bool get isDrawn => isVisible && equation != null;

  void _parse() {
    try {
      equation = Timeline.timeSync(
        'Parse equation',
        () => Equation.parse(source),
      );
      error = null;
    } on EquationException catch (exception) {
      error = exception;
      if (!exception.isIncomplete || source.trim().isEmpty) equation = null;
    }
  }
}

/// A letter whose value is set with a slider.
class Parameter {
  double value = 1;
  double min = -10;
  double max = 10;
}

/// Everything the user has entered. Zooming and drawing progress live elsewhere
/// because they change every frame.
class GraphModel extends ChangeNotifier {
  GraphModel();

  /// Restores what [toJson] stored.
  factory GraphModel.fromJson(Map<String, Object?> json) {
    final model = GraphModel()
      ..space = GraphSpace.values.byName(json['space'] as String)
      ..turns = (json['turns'] as num).toDouble()
      ..seconds = json['seconds'] as int;
    model.items.clear();
    for (final saved in (json['items'] as List).cast<Map<String, Object?>>()) {
      model.items.add(
        PlotItem(saved['source'] as String, Color(saved['color'] as int))
          ..isVisible = saved['isVisible'] as bool,
      );
    }
    final selected = json['selected'] as int;
    if (selected >= 0) model._selected = model.items[selected];
    final hidden = json['hiddenOptions'] as List;
    model.options.removeWhere((option) => hidden.contains(option.name));
    (json['parameters'] as Map<String, Object?>).forEach((letter, saved) {
      final [value, min, max] = (saved as List).cast<num>();
      model.parameters[letter] = Parameter()
        ..value = value.toDouble()
        ..min = min.toDouble()
        ..max = max.toDouble();
    });
    model.items.forEach(model._addParameters);
    return model;
  }

  static const int minSeconds = 1;
  static const int maxSeconds = 10;
  static const double minTurns = 0.25;
  static const double maxTurns = 6;

  /// Every equation. 2D and 3D both show all of them.
  final List<PlotItem> items = [PlotItem('x^3 + y^3 + z^3 = 169', Palette.graphs.first)];

  final Map<String, Parameter> parameters = {};
  final Set<GraphOption> options = {...GraphOption.values};

  GraphSpace space = GraphSpace.flat;
  PlotItem? _selected;

  /// How far polar curves are traced, in full turns.
  double turns = 1;

  /// How long drawing takes.
  int seconds = 6;

  PlotItem? get selected =>
      items.contains(_selected) ? _selected : items.firstOrNull;

  /// A fresh set of variable values with every slider applied.
  Values get values {
    final values = newValues();
    parameters.forEach(
      (letter, parameter) => values[variableIndex(letter)] = parameter.value,
    );
    return values;
  }

  /// Everything worth keeping between launches. Empty equations are left out.
  Map<String, Object?> toJson() {
    final kept = items.where((item) => item.source.trim().isNotEmpty).toList();
    return {
      'items': [
        for (final item in kept)
          {
            'source': item.source,
            'color': item.color.toARGB32(),
            'isVisible': item.isVisible,
          },
      ],
      'selected': selected == null ? -1 : kept.indexOf(selected!),
      'parameters': {
        for (final MapEntry(key: letter, value: parameter)
            in parameters.entries)
          letter: [parameter.value, parameter.min, parameter.max],
      },
      'hiddenOptions': [
        for (final option in GraphOption.values)
          if (!options.contains(option)) option.name,
      ],
      'space': space.name,
      'turns': turns,
      'seconds': seconds,
    };
  }

  void setSpace(GraphSpace value) {
    space = value;
    notifyListeners();
  }

  void select(PlotItem item) {
    _selected = item;
    notifyListeners();
  }

  /// Selects an empty equation, ready to type into.
  void add() {
    _selected = items.where((item) => item.source.trim().isEmpty).firstOrNull;
    if (_selected == null) items.add(_selected = PlotItem('', _nextColor()));
    notifyListeners();
  }

  /// The colour that the fewest graphs use.
  Color _nextColor() {
    int uses(Color color) => items.where((item) => item.color == color).length;
    return Palette.graphs.reduce((a, b) => uses(b) < uses(a) ? b : a);
  }

  void edit(PlotItem item, String source) {
    item
      ..source = source
      .._parse();
    _addParameters(item);
    notifyListeners();
  }

  void _addParameters(PlotItem item) {
    for (final letter in item.equation?.parameters ?? const <String>[]) {
      parameters.putIfAbsent(letter, Parameter.new);
    }
  }

  void remove(PlotItem item) {
    final index = items.indexOf(item);
    items.removeAt(index);
    // Move on to the equation that takes its place.
    _selected = items.isEmpty ? null : items[min(index, items.length - 1)];
    notifyListeners();
  }

  void toggleVisible(PlotItem item) {
    item.isVisible = !item.isVisible;
    notifyListeners();
  }

  void toggleOption(GraphOption option) {
    if (!options.remove(option)) options.add(option);
    notifyListeners();
  }

  void setSeconds(int value) {
    seconds = value.clamp(minSeconds, maxSeconds);
    notifyListeners();
  }

  void setTurns(double value) {
    turns = value.clamp(minTurns, maxTurns);
    notifyListeners();
  }

  /// Sets a slider. An exact value outside its range widens the range.
  void setParameter(String letter, double value, {bool widen = false}) {
    final parameter = parameters[letter]!;
    if (widen) {
      if (value < parameter.min) parameter.min = value;
      if (value > parameter.max) parameter.max = value;
    }
    parameter.value = value.clamp(parameter.min, parameter.max);
    notifyListeners();
  }
}
